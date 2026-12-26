/*
	GuestCalls.h

	Lets the emulated Mac call its own Toolbox, without installing anything
	in it. When a program asks for the next event, it has to expect that
	memory moves and windows change. This is the moment to insert calls:
	the registers are saved, the calls run one after another from two
	instructions on the stack, and then the program continues with the trap
	it was about to execute.

	Used for the clipboard, and to turn on colors that the Macintosh II
	can not start with.

	Part of each core, included by CoreSources.h.

	You can redistribute this file and/or modify it under the terms
	of version 2 of the GNU General Public License as published by
	the Free Software Foundation. See LICENSE.txt.
*/

/* --- traps --- */

#define trapNewPtr 0xA11E
#define trapDisposPtr 0xA01F
#define trapSetHandleSize 0xA024
#define trapTEDispatch 0xA83D
#define trapWaitNextEvent 0xA860
#define trapPaletteDispatch 0xAAA2
#define trap32BitQuickDraw 0xAB03
#define trapUnimplemented 0xA89F
#define trapGetNextEvent 0xA970
#define trapSystemTask 0xA9B4
#define trapTEInit 0xA9CC
#define trapTECopy 0xA9D5
#define trapTECut 0xA9D6
#define trapTEPaste 0xA9DB
#define trapExitToShell 0xA9F4
#define trapZeroScrap 0xA9FC
#define trapGetScrap 0xA9FD
#define trapPutScrap 0xA9FE

/* not used by the Mac OS, ends an inserted call */
#define trapGuestReturn 0xAFFF

#define toolAutoPop 0x0400

/* --- variables of the Mac OS --- */

#define lowCurrentA5 0x0904
#define lowMainDevice 0x08A4
#define lowTEScrpLength 0x0AB0
#define lowTEScrpHandle 0x0AB4
#define lowMMU32Bit 0x0CB2
#define lowToolTable 0x0E00

#define scrapTypeText 0x54455854 /* 'TEXT' */

/* --- inserted calls --- */

enum {
	kGuestIdle,
	kGuestColorVersion,
	kGuestColorDepth,
	kGuestTextBlock,
	kGuestTextZero,
	kGuestTextPut,
	kGuestTextDispose,
	kGuestTextHandle
};

LOCALVAR int GuestStep = kGuestIdle; /* the call that is running */
LOCALVAR ui5r GuestSavedRegs[16];
LOCALVAR CPTR GuestSavedPC;
LOCALVAR ui4r GuestSavedSR;
LOCALVAR CPTR GuestCode;

LOCALPROC GuestBegin(void)
{
	int i;

	for (i = 0; i < 16; ++i) {
		GuestSavedRegs[i] = V_regs.regs[i];
	}
	GuestSavedPC = m68k_getpc();
	GuestSavedSR = m68k_getSR();
	GuestCode = m68k_areg(7) - 4;
}

LOCALPROC GuestEnd(void)
{
	int i;

	for (i = 0; i < 16; ++i) {
		V_regs.regs[i] = GuestSavedRegs[i];
	}
	m68k_setCR(GuestSavedSR);
	m68k_setpc(GuestSavedPC);
	GuestStep = kGuestIdle;
}

/* the arguments follow with GuestPush */
LOCALPROC GuestCall(int step, ui4r trap)
{
	GuestStep = step;
	m68k_areg(7) = GuestCode;
	put_vm_word(GuestCode, trap);
	put_vm_word(GuestCode + 2, trapGuestReturn);
	m68k_setpc(GuestCode);
}

#if EmVidCard
LOCALPROC GuestPushWord(ui4r v)
{
	m68k_areg(7) -= 2;
	put_vm_word(m68k_areg(7), v);
}
#endif

LOCALPROC GuestPushLong(ui5r v)
{
	m68k_areg(7) -= 4;
	put_vm_long(m68k_areg(7), v);
}

/* master pointers contain flags unless the Mac uses 32 bit addresses */
LOCALFUNC CPTR GuestDereference(CPTR handle)
{
	CPTR p = get_vm_long(handle);

#if Use68020
	if (0 == get_vm_byte(lowMMU32Bit))
#endif
	{
		p &= 0x00FFFFFF;
	}
	return p;
}

/* --- programs --- */

/*
	Each program has a clipboard of its own with MultiFinder and System 7,
	and TextEdit has another one. The value of register A5 identifies a
	program.
*/
typedef struct GuestProgram {
	CPTR a5;
	ui5r clipboard; /* number of the newest text it has received */
	blnr textEdit; /* has called TEInit */
} GuestProgram;

#define kGuestPrograms 32

LOCALVAR GuestProgram GuestPrograms[kGuestPrograms];
LOCALVAR int GuestNextProgram = 0;

LOCALFUNC GuestProgram *GuestCurrentProgram(void)
{
	CPTR a5 = get_vm_long(lowCurrentA5);
	GuestProgram *program;
	int i;

	for (i = 0; i < kGuestPrograms; ++i) {
		if (GuestPrograms[i].a5 == a5) {
			return &GuestPrograms[i];
		}
	}
	program = &GuestPrograms[GuestNextProgram];
	GuestNextProgram = (GuestNextProgram + 1) % kGuestPrograms;
	program->a5 = a5;
	program->clipboard = 0;
	program->textEdit = falseblnr;
	return program;
}

/* --- text from the emulated Mac --- */

/* texts up to this number are not newer than what the Mac has itself */
LOCALVAR ui5r GuestOwnClipboard = 0;
/* the program that has changed the clipboard of TextEdit */
LOCALVAR GuestProgram *GuestTextEditCopy = nullpr;

LOCALPROC GuestExportText(CPTR p, ui5r length, blnr isCopying)
{
	ui3p text;
	ui5r i;

	if ((0 == length) || (length > kRAM_Size)) {
		return;
	}
	text = malloc(length);
	if (nullpr != text) {
		for (i = 0; i < length; ++i) {
			text[i] = get_vm_byte(p + i);
		}
		HostCopyText(text, length, isCopying);
		free(text);
	}
	GuestOwnClipboard = HostClipboardNumber();
}

LOCALPROC GuestExportTextEdit(void)
{
	GuestTextEditCopy = nullpr;
	GuestExportText(GuestDereference(get_vm_long(lowTEScrpHandle)),
		get_vm_word(lowTEScrpLength), trueblnr);
}

/* --- text for the emulated Mac --- */

LOCALVAR ui3p GuestText = nullpr;
LOCALVAR ui5r GuestTextLength;
LOCALVAR CPTR GuestTextBlock;
LOCALVAR blnr GuestTextForTextEdit;

LOCALPROC GuestWriteText(CPTR p)
{
	ui5r i;

	for (i = 0; i < GuestTextLength; ++i) {
		put_vm_byte(p + i, GuestText[i]);
	}
}

LOCALFUNC blnr GuestImportText(GuestProgram *program)
{
	ui5r number = HostClipboardNumber();
	size_t length = 0;

	if ((program->clipboard == number) || (GuestOwnClipboard == number))
	{
		return falseblnr;
	}
	program->clipboard = number;
	free(GuestText);
	GuestText = HostClipboardText(&length);
	if ((nullpr == GuestText) || (0 == length)
		|| (length > kRAM_Size / 16))
	{
		return falseblnr;
	}
	GuestTextLength = (ui5r)length;
	GuestTextForTextEdit = program->textEdit && (length <= 32000);

	GuestBegin();
	GuestCall(kGuestTextBlock, trapNewPtr);
	m68k_dreg(0) = GuestTextLength;
	return trueblnr;
}

/* --- colors --- */

#if EmVidCard

LOCALVAR blnr GuestColorDone = falseblnr;

LOCALFUNC CPTR GuestToolAddress(ui4r trap)
{
	return get_vm_long(lowToolTable + 4 * (trap & 0x03FF));
}

LOCALFUNC blnr GuestHasTrap(ui4r trap)
{
	return GuestToolAddress(trap) != GuestToolAddress(trapUnimplemented);
}

/*
	The ROM of the Macintosh II can not draw with 16 or 32 bits per pixel.
	So it starts in black and white, until 32-Bit QuickDraw is loaded.
*/
LOCALFUNC blnr GuestTurnOnColor(void)
{
	if (GuestColorDone) {
		return falseblnr;
	}
	GuestColorDone = trueblnr;
	if ((vMacScreenDepth < 4) || UseColorMode
		|| ! GuestHasTrap(trapPaletteDispatch)
		|| ! GuestHasTrap(trap32BitQuickDraw))
	{
		return falseblnr;
	}

	GuestBegin();
	GuestCall(kGuestColorVersion, trapPaletteDispatch);
	GuestPushWord(0);
	m68k_dreg(0) = 0x0015; /* PMgrVersion */
	return trueblnr;
}

#endif

/* --- hooks --- */

LOCALPROC GuestContinue(void)
{
	switch (GuestStep) {
#if EmVidCard
		case kGuestColorVersion:
			if (get_vm_word(m68k_areg(7)) < 0x0201) {
				break;
			}
			GuestCall(kGuestColorDepth, trapPaletteDispatch);
			GuestPushWord(0);
			GuestPushLong(get_vm_long(lowMainDevice));
			GuestPushWord(1 << vMacScreenDepth);
			GuestPushWord(1); /* change the next flag: */
			GuestPushWord(1); /* colors, not gray */
			m68k_dreg(0) = 0x0A13; /* SetDepth */
			return;
#endif
		case kGuestTextBlock:
			if (0 != (m68k_dreg(0) & 0xFFFF)) {
				break;
			}
			GuestTextBlock = m68k_areg(0);
			GuestWriteText(GuestTextBlock);
			GuestCall(kGuestTextZero, trapZeroScrap);
			GuestPushLong(0);
			return;
		case kGuestTextZero:
			GuestCall(kGuestTextPut, trapPutScrap);
			GuestPushLong(0);
			GuestPushLong(GuestTextLength);
			GuestPushLong(scrapTypeText);
			GuestPushLong(GuestTextBlock);
			return;
		case kGuestTextPut:
			GuestCall(kGuestTextDispose, trapDisposPtr);
			m68k_areg(0) = GuestTextBlock;
			return;
		case kGuestTextDispose:
			if (! GuestTextForTextEdit) {
				break;
			}
			GuestCall(kGuestTextHandle, trapSetHandleSize);
			m68k_areg(0) = get_vm_long(lowTEScrpHandle);
			m68k_dreg(0) = GuestTextLength;
			return;
		case kGuestTextHandle:
			if (0 == (m68k_dreg(0) & 0xFFFF)) {
				GuestWriteText(
					GuestDereference(get_vm_long(lowTEScrpHandle)));
				put_vm_word(lowTEScrpLength, GuestTextLength);
			}
			break;
		default:
			break;
	}
	GuestEnd();
}

/*
	Called for each trap, with the program counter at the trap. True if
	something else is to be executed first.
*/
LOCALFUNC blnr GuestTrap(void)
{
	ui4r trap = get_vm_word(m68k_getpc());
	CPTR arguments = m68k_areg(7);
	blnr isPasting;

	GuestTimingTrap(trap);
	GuestIdleTrap(trap);
	if (0 == (trap & 0x0800)) {
		return falseblnr;
	}
	if (kGuestIdle != GuestStep) {
		if ((trapGuestReturn == trap)
			&& (GuestCode + 2 == m68k_getpc()))
		{
			GuestContinue();
			return trueblnr;
		}
		return falseblnr;
	}
	if (0 != (trap & toolAutoPop)) {
		trap &= ~ toolAutoPop;
		arguments += 4;
	}
	isPasting = trapTEPaste == trap;

	switch (trap) {
		case trapTEInit:
			GuestCurrentProgram()->textEdit = trueblnr;
			return falseblnr;
		case trapExitToShell:
			GuestCurrentProgram()->textEdit = falseblnr;
			return falseblnr;
		case trapTECopy:
		case trapTECut:
			GuestTextEditCopy = GuestCurrentProgram();
			return falseblnr;
		case trapZeroScrap:
			GuestOwnClipboard = HostClipboardNumber();
			return falseblnr;
		case trapPutScrap:
			GuestOwnClipboard = HostClipboardNumber();
			if (scrapTypeText == get_vm_long(arguments + 4)) {
				GuestExportText(get_vm_long(arguments),
					get_vm_long(arguments + 8), falseblnr);
			}
			return falseblnr;
		case trapGetNextEvent:
		case trapWaitNextEvent:
		case trapSystemTask:
		case trapGetScrap:
		case trapTEPaste:
			break;
		case trapTEDispatch:
			isPasting = 0 == get_vm_word(arguments); /* TEStylePaste */
			if (! isPasting) {
				return falseblnr;
			}
			break;
		default:
			return falseblnr;
	}

	if (0 != V_regs.intmask) {
		return falseblnr;
	}

	GuestProgram *program = GuestCurrentProgram();

	if (GuestTextEditCopy == program) {
		GuestExportTextEdit();
	}
	if (isPasting || (trapGetScrap == trap)) {
		HostUpdateClipboard(isPasting);
	}
#if EmVidCard
	else if (GuestTurnOnColor()) {
		return trueblnr;
	}
#endif
	return GuestImportText(program);
}

LOCALPROC GuestReset(void)
{
	GuestTimingReset();
	GuestStep = kGuestIdle;
	(void) memset(GuestPrograms, 0, sizeof(GuestPrograms));
	GuestTextEditCopy = nullpr;
	GuestOwnClipboard = HostClipboardNumber();
	free(GuestText);
	GuestText = nullpr;
#if EmVidCard
	GuestColorDone = falseblnr;
#endif
}
