/*
	Host.h

	What the emulator cores and Host.c know about each other. There is
	one core per model, because the original sources select the hardware at
	compile time. Everything in a core is static except for its Core
	structure.

	You can redistribute this file and/or modify it under the terms
	of version 2 of the GNU General Public License as published by
	the Free Software Foundation. See LICENSE.txt.
*/

#ifndef HOST_H
#define HOST_H

#include "EmulatorCore.h"

/* --- the emulated Mac, set before a core starts --- */

struct HostMachine {
	unsigned int ramBankA;
	unsigned int ramBankB;
	int width;
	int height;
	int depth; /* binary logarithm of the bits per pixel */
	unsigned int videoMemory; /* 0: the picture is in the main memory */
};

extern struct HostMachine HostMachine;

/* --- cores --- */

typedef struct Core {
	unsigned int romSize;
	int driveCount;
	void (*run)(const void *rom);
} Core;

extern const Core Core128K;
extern const Core CorePlus;
extern const Core CoreII;

/* --- services for the cores --- */

/* memory that is released when the emulated Mac has stopped */
void *HostAllocate(size_t size);

/* what the core has to do in the next tick */
typedef struct HostTick {
	unsigned int time; /* number of the current tick */
	unsigned int date; /* seconds since 1904 in local time */
	int speed;
	bool restsWhenIdle;
	bool stop;
	bool reset;
	bool interrupt;
} HostTick;

/* sleeps until the next tick */
void HostWaitForTick(HostTick *tick);

/* false if the next tick is due */
bool HostTickNotOver(void);

/* dlsDelta << 24 | (gmtDelta & 0x00FFFFFF) as in the parameter RAM */
unsigned int HostTimeZone(void);

typedef enum HostEventKind {
	HostEventKey,
	HostEventButton,
	HostEventPosition,
	HostEventDelta,
} HostEventKind;

typedef struct HostEvent {
	HostEventKind kind;
	bool down;
	unsigned char key;
	int x;
	int y;
} HostEvent;

/* NULL if there is no event */
const HostEvent *HostPeekEvent(void);
void HostNextEvent(void);

/* a disk to be inserted, returns false if there is none */
bool HostTakeDisk(int freeDrive, bool *writable);
void HostEjectDisk(int drive);
bool HostTransferDisk(bool write, void *buffer, int drive,
	unsigned int offset, unsigned int count, unsigned int *actual);
unsigned int HostDiskSize(int drive);

typedef struct HostPalette {
	const unsigned short *red;
	const unsigned short *green;
	const unsigned short *blue;
} HostPalette;

/*
	Returns true if the picture changed by more than a blinking insertion
	point.
*/
bool HostUpdateScreen(const unsigned char *screen, bool color,
	const HostPalette *palette, bool paletteChanged);

void HostWriteSound(const unsigned char *samples, unsigned int count);

void HostDidRestart(void);

/* isCopying: the user copies it now, even if it is the same text again */
void HostCopyText(const unsigned char *text, size_t length, bool isCopying);
unsigned char *HostPasteText(size_t *length);

/*
	The last text that was on one of the clipboards. The number changes
	with the text. HostClipboardText returns a copy, to be released with
	free. HostUpdateClipboard asks the app for a newer text.
*/
unsigned int HostClipboardNumber(void);
unsigned char *HostClipboardText(size_t *length);
void HostUpdateClipboard(bool isPasting);

#endif
