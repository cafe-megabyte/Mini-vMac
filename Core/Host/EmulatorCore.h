/*
	EmulatorCore.h

	The interface between the app and the emulator. It has no dependency
	on a user interface, so that apps for other systems can use it too.

	One emulated Mac can run at a time. EmulatorRun blocks its thread
	until the emulated Mac is stopped. All other functions can be called
	from any thread.

	You can redistribute this file and/or modify it under the terms
	of version 2 of the GNU General Public License as published by
	the Free Software Foundation. See LICENSE.txt.
*/

#ifndef EMULATORCORE_H
#define EMULATORCORE_H

#include <CoreFoundation/CFBase.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

CF_ASSUME_NONNULL_BEGIN

typedef CF_CLOSED_ENUM(int32_t, EmulatorModel) {
	EmulatorModel128K = 0,
	EmulatorModelPlus = 1,
	EmulatorModelII = 2,
};

typedef CF_CLOSED_ENUM(int32_t, EmulatorResult) {
	/* the app called EmulatorStop */
	EmulatorResultStopped,
	/* the emulated Mac switched itself off */
	EmulatorResultPoweredOff,
	EmulatorResultAlreadyRunning,
	EmulatorResultInvalidConfiguration,
	EmulatorResultInvalidROM,
	EmulatorResultOutOfMemory,
};

typedef CF_CLOSED_ENUM(int32_t, EmulatorDiskEvent) {
	EmulatorDiskEventInserted,
	/* the emulated Mac ejected the disk, its file is closed now */
	EmulatorDiskEventEjected,
	/* there is no free drive, the file is closed now */
	EmulatorDiskEventNoFreeDrive,
};

typedef struct {
	EmulatorModel model;
	uint32_t ramSize; /* in bytes, see EmulatorRAMSizes */
	uint16_t screenWidth; /* a multiple of 32 */
	uint16_t screenHeight;
	uint8_t bitsPerPixel; /* 1, 2, 4, 8, 16 or 32; always 1 without colour */
	/*
		For tests: runs as fast as possible for this number of ticks (one
		60th of a second in the emulated Mac), with the clock starting at a
		fixed time, so that each run gives the same result.
	*/
	uint32_t testTicks;
} EmulatorConfiguration;

/*
	The callbacks are called in the thread that runs EmulatorRun.
	The disk identifier is the one passed to EmulatorInsertDisk.
*/
typedef struct {
	void *_Nullable context;
	void (*_Nullable diskEvent)(void *_Nullable context, int32_t disk,
		EmulatorDiskEvent event);
	/*
		The emulated Mac starts or restarts. It has ejected its disks
		before a restart, so the app may want to insert them again.
	*/
	void (*_Nullable restarted)(void *_Nullable context);
	/* text in Mac OS Roman from the emulated Mac for the clipboard */
	void (*_Nullable copyText)(void *_Nullable context,
		const uint8_t *text, size_t length);
	/*
		The clipboard as text in Mac OS Roman, because a program in the
		emulated Mac asks for it. Some programs do so all the time, isPasting
		is true if it really inserts the text. The result is allocated with
		malloc and released by the emulator. NULL if there is no text.
	*/
	uint8_t *_Nullable (*_Nullable pasteText)(void *_Nullable context,
		bool isPasting, size_t *length);
} EmulatorCallbacks;

/* --- properties of the models --- */

/* fills in up to capacity sizes in bytes in ascending order, returns the count */
int EmulatorRAMSizes(EmulatorModel model, uint32_t *sizes, int capacity);

int EmulatorDriveCount(EmulatorModel model);

/* size of the ROM in bytes */
size_t EmulatorROMSize(EmulatorModel model);

/* checks the size and the checksum in the first four bytes */
bool EmulatorROMFits(EmulatorModel model, const void *rom, size_t size);

/*
	Whether the emulated Mac can use this resolution and depth. The
	Macintosh II has up to 4 MB of video memory, the others 256 KB.
*/
bool EmulatorScreenFits(EmulatorModel model, int width, int height,
	int bitsPerPixel);

/* --- running --- */

EmulatorResult EmulatorRun(const EmulatorConfiguration *configuration,
	const void *rom, size_t romSize, const EmulatorCallbacks *callbacks);

/* also cancels an EmulatorRun that is just starting */
void EmulatorStop(void);

/*
	Call it before each EmulatorRun, in the order in which the runs are
	started. Resets the requests of the previous run.
*/
void EmulatorPrepare(void);

/* the reset switch */
void EmulatorReset(void);

/* the interrupt switch */
void EmulatorInterrupt(void);

void EmulatorSetPaused(bool paused);

/* 0 to 5: 1x, 2x, 4x, 8x, 16x, 32x; -1: as fast as possible */
void EmulatorSetSpeed(int speed);

/*
	Whether the emulated Mac runs at its original speed while it only waits,
	so that it does not keep this device busy. This is the default. Without
	it, it always runs at the speed that is set.
*/
void EmulatorSetRestsWhenIdle(bool rests);

/* --- clipboard --- */

/*
	Text in Mac OS Roman for the clipboard of the emulated Mac. Programs get
	it before the next event, so call it before the keys for Paste.
*/
void EmulatorSetClipboard(const uint8_t *text, size_t length);

/* --- input --- */

/* virtual key codes of the Mac, the emulated Mac uses the same ones */
void EmulatorKey(uint8_t key, bool down);
void EmulatorMouseButton(bool down);
void EmulatorMouseMoveTo(int x, int y);
void EmulatorMouseMoveBy(int dx, int dy);

/* --- disks --- */

/*
	Takes over the file descriptor and closes it when the disk is ejected or
	the emulated Mac stops. The disk is inserted at the next opportunity.
*/
void EmulatorInsertDisk(int32_t disk, int fileDescriptor, bool writable);

/* number of write accesses to an inserted disk so far */
uint64_t EmulatorDiskWriteCount(int32_t disk);

/* --- screen --- */

/* changes with each new picture */
uint64_t EmulatorFrameNumber(void);

/*
	Copies the picture as 32 bit BGRA. Returns false if there is no picture
	of this size.
*/
bool EmulatorCopyFrame(void *pixels, size_t bytesPerRow, int width,
	int height);

/* --- sound --- */

#define EmulatorSampleRate 22254.545454

/* for the audio thread, fills up with silence if necessary */
void EmulatorReadSound(float *samples, uint32_t count);

CF_ASSUME_NONNULL_END

#endif
