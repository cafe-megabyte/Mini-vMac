/*
	CoreGlue.h

	What the original Mini vMac calls the operating system glue: the
	functions and variables that a core expects from its environment, based
	on COMOSGLU.h and PBUFSTDC.h. Included at the end of each core.

	Copyright (C) 2009, 2018 Paul C. Pratt (original files)
	Changed in December 2026

	You can redistribute this file and/or modify it under the terms
	of version 2 of the GNU General Public License as published by
	the Free Software Foundation. See LICENSE.txt.
*/

/* --- time and requests --- */

LOCALPROC SetRestsWhenIdle(bool value)
{
	RestsWhenIdle = value;
#if Use68020
	/* programs on this model often work without drawing anything */
	WantNotAutoSlow = trueblnr;
#else
	WantNotAutoSlow = ! value;
#endif
}

GLOBALOSGLUPROC WaitForNextTick(void)
{
	HostTick tick;
	bool writable;
	int drive;

	HostWaitForTick(&tick);

	OnTrueTime = tick.time;
	CurMacDateInSeconds = tick.date;
	SpeedValue = (ui3b)tick.speed;
	SetRestsWhenIdle(tick.restsWhenIdle);
	if (tick.stop) {
		ForceMacOff = trueblnr;
	}
	if (tick.reset) {
		WantMacReset = trueblnr;
	}
	if (tick.interrupt) {
		WantMacInterrupt = trueblnr;
	}

	do {
		for (drive = 0; drive < NumDrives; ++drive) {
			if (! vSonyIsInserted(drive)) {
				break;
			}
		}
		if (NumDrives == drive) {
			drive = -1;
		}
		if (! HostTakeDisk(drive, &writable)) {
			break;
		}
		vSonyInsertedMask |= ((ui5b)1 << drive);
		if (writable) {
			vSonyWritableMask |= ((ui5b)1 << drive);
		}
		QuietEnds();
	} while (1);
}

GLOBALOSGLUFUNC blnr ExtraTimeNotOver(void)
{
	return HostTickNotOver();
}

/* --- memory --- */

GLOBALOSGLUPROC ReserveAllocOneBlock(ui3p *p, uimr n, ui3r align,
	blnr FillOnes)
{
	UnusedParam(align);
	*p = HostAllocate(n);
	if (FillOnes) {
		(void) memset(*p, 0xFF, n);
	}
}

GLOBALOSGLUPROC MyMoveBytes(anyp srcPtr, anyp destPtr, si5b byteCount)
{
	(void) memcpy(destPtr, srcPtr, (size_t)byteCount);
}

/* --- input --- */

GLOBALOSGLUFUNC MyEvtQEl * MyEvtQOutP(void)
{
	static MyEvtQEl element;
	const HostEvent *event = HostPeekEvent();

	if (NULL == event) {
		return nullpr;
	}
	QuietEnds();
	switch (event->kind) {
		case HostEventKey:
			element.kind = MyEvtQElKindKey;
			element.u.press.key = event->key;
			element.u.press.down = event->down;
			break;
		case HostEventButton:
			element.kind = MyEvtQElKindMouseButton;
			element.u.press.key = 0;
			element.u.press.down = event->down;
			break;
		case HostEventPosition:
			element.kind = MyEvtQElKindMousePos;
			element.u.pos.h = (ui4b)event->x;
			element.u.pos.v = (ui4b)event->y;
			break;
		case HostEventDelta:
			element.kind = MyEvtQElKindMouseDelta;
			element.u.pos.h = (ui4b)event->x;
			element.u.pos.v = (ui4b)event->y;
			break;
	}
	return &element;
}

GLOBALOSGLUPROC MyEvtQOutDone(void)
{
	HostNextEvent();
}

/* --- disks --- */

GLOBALOSGLUFUNC tMacErr vSonyTransfer(blnr IsWrite, ui3p Buffer,
	tDrive Drive_No, ui5r Sony_Start, ui5r Sony_Count,
	ui5r *Sony_ActCount)
{
	unsigned int actual;
	bool ok = HostTransferDisk(IsWrite, Buffer, Drive_No, Sony_Start,
		Sony_Count, &actual);

	if (nullpr != Sony_ActCount) {
		*Sony_ActCount = actual;
	}
	return ok ? mnvm_noErr : IsWrite ? mnvm_miscErr : mnvm_eofErr;
}

GLOBALOSGLUFUNC tMacErr vSonyEject(tDrive Drive_No)
{
	vSonyWritableMask &= ~ ((ui5b)1 << Drive_No);
	vSonyInsertedMask &= ~ ((ui5b)1 << Drive_No);
	HostEjectDisk(Drive_No);
	return mnvm_noErr;
}

GLOBALOSGLUFUNC tMacErr vSonyGetSize(tDrive Drive_No, ui5r *Sony_Count)
{
	*Sony_Count = HostDiskSize(Drive_No);
	return mnvm_noErr;
}

GLOBALOSGLUFUNC blnr AnyDiskInserted(void)
{
	return 0 != vSonyInsertedMask;
}

GLOBALOSGLUPROC DiskRevokeWritable(tDrive Drive_No)
{
	vSonyWritableMask &= ~ ((ui5b)1 << Drive_No);
}

/* --- screen --- */

GLOBALOSGLUPROC Screen_OutputFrame(ui3p screencurrentbuff)
{
	const HostPalette palette = {
		.red = CLUT_reds, .green = CLUT_greens, .blue = CLUT_blues
	};

	if (! EmVideoDisable) {
		blnr changed = ColorMappingChanged;

		ColorMappingChanged = falseblnr;
		if (HostUpdateScreen(screencurrentbuff, UseColorMode, &palette,
			changed))
		{
			QuietEnds();
		}
	}
}

GLOBALOSGLUPROC DoneWithDrawingForTick(void)
{
}

/* --- sound --- */

LOCALVAR tbSoundSamp SoundSamples[1024];

GLOBALOSGLUFUNC tpSoundSamp MySound_BeginWrite(ui4r n, ui4r *actL)
{
	*actL = (n < sizeof(SoundSamples)) ? n : (ui4r)sizeof(SoundSamples);
	return SoundSamples;
}

GLOBALOSGLUPROC MySound_EndWrite(ui4r actL)
{
	HostWriteSound(SoundSamples, actL);
}

/* --- parameter buffers --- */

LOCALVAR ui3p PbufDat[NumPbufs];
LOCALVAR ui5r PbufSize[NumPbufs];

LOCALFUNC tMacErr PbufNewFromPtr(ui3p p, ui5b count, tPbuf *r)
{
	tPbuf i;

	for (i = 0; i < NumPbufs; ++i) {
		if (nullpr == PbufDat[i]) {
			PbufDat[i] = p;
			PbufSize[i] = count;
			*r = i;
			return mnvm_noErr;
		}
	}
	free(p);
	return mnvm_miscErr;
}

GLOBALOSGLUFUNC tMacErr PbufNew(ui5b count, tPbuf *r)
{
	/* more than the emulated Mac has memory can only be a mistake */
	ui3p p = (count > kRAM_Size) ? nullpr : calloc(1, (size_t)count + 1);

	return (nullpr == p) ? mnvm_miscErr : PbufNewFromPtr(p, count, r);
}

GLOBALOSGLUPROC PbufDispose(tPbuf i)
{
	free(PbufDat[i]);
	PbufDat[i] = nullpr;
}

GLOBALOSGLUFUNC tMacErr CheckPbuf(tPbuf Pbuf_No)
{
	return (Pbuf_No >= NumPbufs) ? mnvm_nsDrvErr
		: (nullpr == PbufDat[Pbuf_No]) ? mnvm_offLinErr
		: mnvm_noErr;
}

GLOBALOSGLUFUNC tMacErr PbufGetSize(tPbuf Pbuf_No, ui5r *Count)
{
	tMacErr result = CheckPbuf(Pbuf_No);

	if (mnvm_noErr == result) {
		*Count = PbufSize[Pbuf_No];
	}
	return result;
}

GLOBALOSGLUPROC PbufTransfer(ui3p Buffer, tPbuf i, ui5r offset,
	ui5r count, blnr IsWrite)
{
	if (IsWrite) {
		(void) memcpy(PbufDat[i] + offset, Buffer, count);
	} else {
		(void) memcpy(Buffer, PbufDat[i] + offset, count);
	}
}

/* --- clipboard, for the tools ClipIn and ClipOut --- */

GLOBALOSGLUFUNC tMacErr HTCEexport(tPbuf i)
{
	HostCopyText(PbufDat[i], PbufSize[i], trueblnr);
	PbufDispose(i);
	return mnvm_noErr;
}

GLOBALOSGLUFUNC tMacErr HTCEimport(tPbuf *r)
{
	size_t length = 0;
	ui3p text = HostPasteText(&length);

	return (nullpr == text) ? mnvm_miscErr
		: PbufNewFromPtr(text, (ui5b)length, r);
}

/* --- running --- */

/*
	The core keeps its state in static variables. The first run saves their
	initial values, each further run restores them.
*/
extern char StateStart[] __asm(CoreStateStart);
extern char StateEnd[] __asm(CoreStateEnd);
extern char DataStart[] __asm(CoreDataStart);
extern char DataEnd[] __asm(CoreDataEnd);

static void RunCore(const void *rom)
{
	static char *initialData
		__attribute__((section("__DATA,__data"))) = NULL;
	size_t dataSize = (size_t)(DataEnd - DataStart);

	if (NULL == initialData) {
		initialData = malloc(dataSize);
		if (NULL == initialData) {
			abort();
		}
		(void) memcpy(initialData, DataStart, dataSize);
	} else {
		(void) memcpy(DataStart, initialData, dataSize);
		(void) memset(StateStart, 0, (size_t)(StateEnd - StateStart));
	}

	ReserveAllocOneBlock(&ROM, kROM_Size, 5, falseblnr);
	(void) memcpy(ROM, rom, kROM_Size);
	EmulationReserveAlloc();

	HostTick tick;
	HostWaitForTick(&tick);
	CurMacDateInSeconds = tick.date;
	CurMacDelta = HostTimeZone();
	SpeedValue = (ui3b)tick.speed;
	ColorModeWorks = 0 != vMacScreenDepth;
	SetRestsWhenIdle(tick.restsWhenIdle);

	if (! tick.stop) {
		ProgramMain();
	}

	for (tPbuf i = 0; i < NumPbufs; ++i) {
		PbufDispose(i);
	}
	GuestReset();
}

const Core CoreName = {
	.romSize = kROM_Size,
	.driveCount = NumDrives,
	.run = RunCore,
};
