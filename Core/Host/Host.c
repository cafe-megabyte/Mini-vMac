/*
	Host.c

	Connects the emulator cores with the app: time, input, disks, screen
	and sound. Compiled once for all models.

	You can redistribute this file and/or modify it under the terms
	of version 2 of the GNU General Public License as published by
	the Free Software Foundation. See LICENSE.txt.
*/

#include "Host.h"

#include <mach/mach_time.h>
#include <os/lock.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

struct HostMachine HostMachine;

/* --- models --- */

typedef struct MemoryBanks {
	unsigned int bankA;
	unsigned int bankB;
} MemoryBanks;

typedef struct ModelInfo {
	const Core *core;
	const MemoryBanks *banks;
	int bankCount;
	const uint32_t *checksums;
	int checksumCount;
	int width; /* of the built-in screen, 0 if there is none */
	int height;
	int maxDepth;
	unsigned int minVideoMemory;
	unsigned int maxVideoMemory;
} ModelInfo;

#define KB(n) ((n) * 1024u)
#define MB(n) ((n) * 1024u * 1024u)
#define CountOf(array) ((int)(sizeof(array) / sizeof((array)[0])))

static const MemoryBanks banks128K[] = {
	{ KB(128), 0 }, { KB(512), 0 }
};
static const MemoryBanks banksPlus[] = {
	{ KB(512), KB(512) }, { MB(2), 0 }, { MB(2), KB(512) }, { MB(2), MB(2) }
};
static const MemoryBanks banksII[] = {
	{ MB(1), 0 }, { MB(1), MB(1) }, { MB(4), 0 }, { MB(4), MB(1) },
	{ MB(4), MB(4) }
};

static const uint32_t checksums128K[] = { 0x28BA61CE, 0x28BA4E50 };
static const uint32_t checksumsPlus[] = {
	0x4D1EEEE1, 0x4D1EEAE1, 0x4D1F8172
};
static const uint32_t checksumsII[] = { 0x9779D2C4, 0x97221136 };

static const ModelInfo models[] = {
	{ &Core128K, banks128K, CountOf(banks128K),
		checksums128K, CountOf(checksums128K), 512, 342, 0,
		KB(16), KB(256) },
	{ &CorePlus, banksPlus, CountOf(banksPlus),
		checksumsPlus, CountOf(checksumsPlus), 512, 342, 0,
		KB(16), KB(256) },
	{ &CoreII, banksII, CountOf(banksII),
		checksumsII, CountOf(checksumsII), 0, 0, 5,
		KB(32), MB(4) },
};

static const ModelInfo *Model(EmulatorModel model)
{
	return ((model >= 0) && (model < CountOf(models)))
		? &models[model] : NULL;
}

int EmulatorRAMSizes(EmulatorModel model, uint32_t *sizes, int capacity)
{
	const ModelInfo *info = Model(model);
	int count = (NULL == info) ? 0 : info->bankCount;

	for (int i = 0; (i < count) && (i < capacity); ++i) {
		sizes[i] = info->banks[i].bankA + info->banks[i].bankB;
	}
	return (count < capacity) ? count : capacity;
}

int EmulatorDriveCount(EmulatorModel model)
{
	const ModelInfo *info = Model(model);

	return (NULL == info) ? 0 : info->core->driveCount;
}

size_t EmulatorROMSize(EmulatorModel model)
{
	const ModelInfo *info = Model(model);

	return (NULL == info) ? 0 : info->core->romSize;
}

bool EmulatorROMFits(EmulatorModel model, const void *rom, size_t size)
{
	const ModelInfo *info = Model(model);
	const uint8_t *p = rom;

	if ((NULL == info) || (size != info->core->romSize)) {
		return false;
	}

	uint32_t checksum = ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16)
		| ((uint32_t)p[2] << 8) | p[3];
	for (int i = 0; i < info->checksumCount; ++i) {
		if (info->checksums[i] == checksum) {
			return true;
		}
	}
	return false;
}

static int DepthForBits(int bitsPerPixel)
{
	for (int depth = 0; depth <= 5; ++depth) {
		if ((1 << depth) == bitsPerPixel) {
			return depth;
		}
	}
	return -1;
}

/* returns false if the screen does not fit */
static bool VideoMemory(const ModelInfo *info, int width, int height,
	int bitsPerPixel, unsigned int *size)
{
	int depth = DepthForBits(bitsPerPixel);

	if ((depth < 0) || (depth > info->maxDepth)
		|| (width < 128) || (width > 8192) || (0 != (width % 32))
		|| (height < 128) || (height > 8192))
	{
		return false;
	}
	if ((width == info->width) && (height == info->height)) {
		*size = 0;
		return true;
	}
	if ((0 != info->width)
		&& ((width < info->width) || (height < info->height)))
	{
		/* the ROM patches need at least the size of the built-in screen */
		return false;
	}

	uint64_t needed = (((uint64_t)width * (uint64_t)height) << depth) / 8;
	unsigned int memory = info->minVideoMemory;
	while (memory < needed) {
		if (memory >= info->maxVideoMemory) {
			return false;
		}
		memory *= 2;
	}
	*size = memory;
	return true;
}

bool EmulatorScreenFits(EmulatorModel model, int width, int height,
	int bitsPerPixel)
{
	const ModelInfo *info = Model(model);
	unsigned int size;

	return (NULL != info)
		&& VideoMemory(info, width, height, bitsPerPixel, &size);
}

/* --- state --- */

#define MaxDrives 32
#define MaxPendingDisks 32
#define MaxEvents 1024 /* must be a power of 2 */

typedef struct Disk {
	int32_t identifier;
	int file; /* -1: no disk */
	bool writable;
	uint64_t size;
	uint64_t writes;
} Disk;

/* guards the requests, events and disks */
static pthread_mutex_t requestLock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t requestChanged = PTHREAD_COND_INITIALIZER;

static bool running = false;
static bool stopRequested = false;
static bool resetRequested = false;
static bool interruptRequested = false;
static bool paused = false;
static int speed = 0;
static bool restsWhenIdle = true;

static HostEvent events[MaxEvents];
static unsigned int eventsIn = 0;
static unsigned int eventsOut = 0;

static Disk pendingDisks[MaxPendingDisks];
static int pendingDiskCount = 0;
static Disk disks[MaxDrives];

/* only used by the thread of the emulated Mac */
static EmulatorCallbacks callbacks;
static HostEvent currentEvent;
static uint32_t testTicks = 0;

static void ReportDisk(int32_t disk, EmulatorDiskEvent event)
{
	if (NULL != callbacks.diskEvent) {
		callbacks.diskEvent(callbacks.context, disk, event);
	}
}

/* --- memory --- */

#define MaxBlocks 16

static void *blocks[MaxBlocks];
static int blockCount = 0;

void *HostAllocate(size_t size)
{
	void *block = (blockCount < MaxBlocks) ? calloc(1, size) : NULL;

	if (NULL == block) {
		/* a few megabytes at most, there is no reasonable way to go on */
		abort();
	}
	blocks[blockCount++] = block;
	return block;
}

static void ReleaseMemory(void)
{
	while (blockCount > 0) {
		free(blocks[--blockCount]);
	}
}

/* --- time --- */

#define TicksPerSecond 60.14742
#define SecondsFrom1904To1970 2082844800u
#define MaxTicksBehind 16

static uint64_t tickOrigin; /* in nanoseconds */
static unsigned int tickNumber; /* since tickOrigin */
static unsigned int tickCount; /* since the start of the emulated Mac */

static uint64_t Now(void)
{
	return clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
}

static uint64_t TickStart(unsigned int number)
{
	return tickOrigin + (uint64_t)(number * (1e9 / TicksPerSecond));
}

static void RestartTime(void)
{
	tickOrigin = Now();
	tickNumber = 0;
}

static void WaitUntil(uint64_t nanoseconds)
{
	struct timespec duration;
	uint64_t now = Now();

	if (nanoseconds > now) {
		uint64_t difference = nanoseconds - now;
		duration.tv_sec = (time_t)(difference / 1000000000u);
		duration.tv_nsec = (long)(difference % 1000000000u);
		nanosleep(&duration, NULL);
	}
}

static unsigned int CurrentDate(void)
{
	if (0 != testTicks) {
		return 3000000000u + tickCount / 60;
	}

	time_t now = time(NULL);
	struct tm local;
	localtime_r(&now, &local);
	return (unsigned int)((uint64_t)now + (uint64_t)local.tm_gmtoff
		+ SecondsFrom1904To1970);
}

unsigned int HostTimeZone(void)
{
	if (0 != testTicks) {
		return 0;
	}

	time_t now = time(NULL);
	struct tm local;
	localtime_r(&now, &local);
	return ((unsigned int)local.tm_gmtoff & 0x00FFFFFF)
		| ((local.tm_isdst > 0) ? 0x80000000 : 0);
}

/* call with requestLock */
static void TakeRequests(HostTick *tick)
{
	tick->stop = stopRequested;
	tick->reset = resetRequested;
	tick->interrupt = interruptRequested;
	tick->speed = speed;
	tick->restsWhenIdle = restsWhenIdle;
	resetRequested = false;
	interruptRequested = false;
}

void HostWaitForTick(HostTick *tick)
{
	unsigned int before = tickNumber;

	if (0 == testTicks) {
		WaitUntil(TickStart(tickNumber + 1));
	}

	pthread_mutex_lock(&requestLock);
	if (paused && ! stopRequested) {
		do {
			pthread_cond_wait(&requestChanged, &requestLock);
		} while (paused && ! stopRequested);
		RestartTime();
		before = 0;
	}
	TakeRequests(tick);
	pthread_mutex_unlock(&requestLock);

	if (0 != testTicks) {
		tickNumber = before + 1;
		if (tickCount >= testTicks) {
			tick->stop = true;
		}
	} else {
		double elapsed = (double)(Now() - tickOrigin);
		tickNumber = (unsigned int)(elapsed * (TicksPerSecond / 1e9));
		if ((tickNumber <= before)
			|| ((tickNumber - before) > MaxTicksBehind))
		{
			/* was asleep or stopped in a debugger */
			RestartTime();
			before = 0;
			tickNumber = 1;
			tickOrigin -= (uint64_t)(1e9 / TicksPerSecond);
		}
	}

	tickCount += tickNumber - before;
	tick->time = tickCount;
	tick->date = CurrentDate();
}

bool HostTickNotOver(void)
{
	return (0 != testTicks) || (Now() < TickStart(tickNumber + 1));
}

/* --- requests of the app --- */

/* the last text that was on one of the clipboards */
static os_unfair_lock clipboardLock = OS_UNFAIR_LOCK_INIT;
static uint8_t *clipboardText = NULL;
static size_t clipboardLength = 0;
static atomic_uint clipboardNumber = 0;

void EmulatorPrepare(void)
{
	pthread_mutex_lock(&requestLock);
	stopRequested = false;
	resetRequested = false;
	interruptRequested = false;
	paused = false;
	eventsIn = 0;
	eventsOut = 0;
	pthread_mutex_unlock(&requestLock);

	os_unfair_lock_lock(&clipboardLock);
	free(clipboardText);
	clipboardText = NULL;
	clipboardLength = 0;
	atomic_store(&clipboardNumber, 0);
	os_unfair_lock_unlock(&clipboardLock);
}

void EmulatorStop(void)
{
	pthread_mutex_lock(&requestLock);
	stopRequested = true;
	pthread_cond_signal(&requestChanged);
	pthread_mutex_unlock(&requestLock);
}

void EmulatorReset(void)
{
	pthread_mutex_lock(&requestLock);
	resetRequested = true;
	pthread_mutex_unlock(&requestLock);
}

void EmulatorInterrupt(void)
{
	pthread_mutex_lock(&requestLock);
	interruptRequested = true;
	pthread_mutex_unlock(&requestLock);
}

void EmulatorSetPaused(bool value)
{
	pthread_mutex_lock(&requestLock);
	paused = value;
	pthread_cond_signal(&requestChanged);
	pthread_mutex_unlock(&requestLock);
}

void EmulatorSetSpeed(int value)
{
	pthread_mutex_lock(&requestLock);
	speed = (value < -1) ? -1 : (value > 5) ? 5 : value;
	pthread_mutex_unlock(&requestLock);
}

void EmulatorSetRestsWhenIdle(bool value)
{
	pthread_mutex_lock(&requestLock);
	restsWhenIdle = value;
	pthread_mutex_unlock(&requestLock);
}

/* --- input --- */

static void AddEvent(HostEvent event)
{
	pthread_mutex_lock(&requestLock);
	if (running) {
		HostEvent *last = (eventsIn == eventsOut)
			? NULL : &events[(eventsIn - 1) % MaxEvents];

		if ((NULL != last) && (last->kind == event.kind)
			&& (HostEventPosition == event.kind))
		{
			*last = event;
		} else if ((NULL != last) && (last->kind == event.kind)
			&& (HostEventDelta == event.kind))
		{
			last->x += event.x;
			last->y += event.y;
		} else if ((eventsIn - eventsOut) < MaxEvents) {
			events[eventsIn % MaxEvents] = event;
			++eventsIn;
		}
	}
	pthread_mutex_unlock(&requestLock);
}

void EmulatorKey(uint8_t key, bool down)
{
	AddEvent((HostEvent){ .kind = HostEventKey, .key = key, .down = down });
}

void EmulatorMouseButton(bool down)
{
	AddEvent((HostEvent){ .kind = HostEventButton, .down = down });
}

void EmulatorMouseMoveTo(int x, int y)
{
	AddEvent((HostEvent){ .kind = HostEventPosition, .x = x, .y = y });
}

void EmulatorMouseMoveBy(int dx, int dy)
{
	AddEvent((HostEvent){ .kind = HostEventDelta, .x = dx, .y = dy });
}

const HostEvent *HostPeekEvent(void)
{
	bool available;

	/* the copy stays valid while the app adds to the event */
	pthread_mutex_lock(&requestLock);
	available = eventsIn != eventsOut;
	if (available) {
		currentEvent = events[eventsOut % MaxEvents];
	}
	pthread_mutex_unlock(&requestLock);
	return available ? &currentEvent : NULL;
}

void HostNextEvent(void)
{
	pthread_mutex_lock(&requestLock);
	if (eventsIn != eventsOut) {
		HostEvent *event = &events[eventsOut % MaxEvents];

		if ((HostEventDelta == event->kind)
			&& ((event->x != currentEvent.x)
				|| (event->y != currentEvent.y)))
		{
			/* moved further in the meantime, keep the rest */
			event->x -= currentEvent.x;
			event->y -= currentEvent.y;
		} else {
			++eventsOut;
		}
	}
	pthread_mutex_unlock(&requestLock);
}

/* --- disks --- */

void EmulatorInsertDisk(int32_t identifier, int file, bool writable)
{
	struct stat status;
	Disk disk = {
		.identifier = identifier,
		.file = file,
		.writable = writable,
		.size = (0 == fstat(file, &status)) ? (uint64_t)status.st_size : 0,
	};

	pthread_mutex_lock(&requestLock);
	if (pendingDiskCount < MaxPendingDisks) {
		pendingDisks[pendingDiskCount++] = disk;
		file = -1;
	}
	pthread_mutex_unlock(&requestLock);
	if (file >= 0) {
		close(file);
	}
}

uint64_t EmulatorDiskWriteCount(int32_t identifier)
{
	uint64_t writes = 0;

	pthread_mutex_lock(&requestLock);
	for (int i = 0; i < MaxDrives; ++i) {
		if ((disks[i].file >= 0) && (disks[i].identifier == identifier)) {
			writes = disks[i].writes;
		}
	}
	pthread_mutex_unlock(&requestLock);
	return writes;
}

bool HostTakeDisk(int freeDrive, bool *writable)
{
	Disk disk = { .file = -1 };

	pthread_mutex_lock(&requestLock);
	if (pendingDiskCount > 0) {
		disk = pendingDisks[0];
		--pendingDiskCount;
		memmove(&pendingDisks[0], &pendingDisks[1],
			(size_t)pendingDiskCount * sizeof(Disk));
		if (freeDrive >= 0) {
			disks[freeDrive] = disk;
		}
	}
	pthread_mutex_unlock(&requestLock);

	if (disk.file < 0) {
		return false;
	}
	if (freeDrive < 0) {
		close(disk.file);
		ReportDisk(disk.identifier, EmulatorDiskEventNoFreeDrive);
		return false;
	}
	*writable = disk.writable;
	ReportDisk(disk.identifier, EmulatorDiskEventInserted);
	return true;
}

void HostEjectDisk(int drive)
{
	Disk disk;

	pthread_mutex_lock(&requestLock);
	disk = disks[drive];
	disks[drive].file = -1;
	pthread_mutex_unlock(&requestLock);

	if (disk.file >= 0) {
		close(disk.file);
		ReportDisk(disk.identifier, EmulatorDiskEventEjected);
	}
}

unsigned int HostDiskSize(int drive)
{
	/* the emulated Mac can only address 4 GB */
	uint64_t size = disks[drive].size;

	return (size > 0xFFFFFE00u) ? 0xFFFFFE00u : (unsigned int)size;
}

bool HostTransferDisk(bool write, void *buffer, int drive,
	unsigned int offset, unsigned int count, unsigned int *actual)
{
	Disk *disk = &disks[drive];
	unsigned int done = 0;

	*actual = 0;
	if (disk->file < 0) {
		return false;
	}
	if (write) {
		if (! disk->writable || ((uint64_t)offset + count > disk->size)) {
			return false;
		}
		pthread_mutex_lock(&requestLock);
		++disk->writes;
		pthread_mutex_unlock(&requestLock);
	}
	while (done < count) {
		char *p = (char *)buffer + done;
		off_t position = (off_t)offset + (off_t)done;
		ssize_t n = write
			? pwrite(disk->file, p, count - done, position)
			: pread(disk->file, p, count - done, position);
		if (n <= 0) {
			break;
		}
		done += (unsigned int)n;
	}
	*actual = done;
	return done == count;
}

static void CloseDisks(void)
{
	for (int i = 0; i < MaxDrives; ++i) {
		HostEjectDisk(i);
	}

	Disk rest[MaxPendingDisks];
	int count;

	pthread_mutex_lock(&requestLock);
	count = pendingDiskCount;
	memcpy(rest, pendingDisks, (size_t)count * sizeof(Disk));
	pendingDiskCount = 0;
	pthread_mutex_unlock(&requestLock);

	for (int i = 0; i < count; ++i) {
		close(rest[i].file);
		ReportDisk(rest[i].identifier, EmulatorDiskEventEjected);
	}
}

/* --- screen --- */

static os_unfair_lock frameLock = OS_UNFAIR_LOCK_INIT;
static uint32_t *framePixels = NULL; /* BGRA, guarded by frameLock */
static int frameWidth = 0;
static int frameHeight = 0;
static _Atomic uint64_t frameNumber = 0;

/* only used by the thread of the emulated Mac */
static uint8_t *previousScreen = NULL;
static bool previousColor = false;
static uint32_t colors[256];
static int quietLeft;
static int quietRight;
static int quietTop;
static int quietBottom;

static void ResetQuietArea(void)
{
	quietLeft = INT32_MAX;
	quietRight = 0;
	quietTop = INT32_MAX;
	quietBottom = 0;
}

static bool PrepareScreen(void)
{
	size_t pixels = (size_t)HostMachine.width * (size_t)HostMachine.height;
	uint32_t *frame = malloc(pixels * 4);

	previousScreen = calloc(1, (pixels << HostMachine.depth) / 8);
	if ((NULL == frame) || (NULL == previousScreen)) {
		free(frame);
		free(previousScreen);
		previousScreen = NULL;
		return false;
	}
	for (size_t i = 0; i < pixels; ++i) {
		frame[i] = 0xFFFFFFFF;
	}
	previousColor = false;
	colors[0] = 0xFFFFFFFF;
	colors[1] = 0xFF000000;
	ResetQuietArea();

	os_unfair_lock_lock(&frameLock);
	free(framePixels);
	framePixels = frame;
	frameWidth = HostMachine.width;
	frameHeight = HostMachine.height;
	os_unfair_lock_unlock(&frameLock);
	atomic_fetch_add(&frameNumber, 1);
	return true;
}

static void ConvertRow(const uint8_t *source, uint32_t *pixels, int width,
	int depth)
{
	switch (depth) {
		case 3:
			for (int x = 0; x < width; ++x) {
				pixels[x] = colors[source[x]];
			}
			break;
		case 4:
			for (int x = 0; x < width; ++x) {
				uint32_t v = ((uint32_t)source[2 * x] << 8)
					| source[2 * x + 1];
				uint32_t r = (v >> 10) & 31;
				uint32_t g = (v >> 5) & 31;
				uint32_t b = v & 31;
				pixels[x] = 0xFF000000
					| (((r << 3) | (r >> 2)) << 16)
					| (((g << 3) | (g >> 2)) << 8)
					| ((b << 3) | (b >> 2));
			}
			break;
		case 5:
			for (int x = 0; x < width; ++x) {
				pixels[x] = 0xFF000000
					| ((uint32_t)source[4 * x + 1] << 16)
					| ((uint32_t)source[4 * x + 2] << 8)
					| source[4 * x + 3];
			}
			break;
		default: {
			int bits = 1 << depth;
			uint32_t mask = (1u << bits) - 1;
			for (int x = 0; x < width; ) {
				uint32_t v = source[x * bits / 8];
				for (int shift = 8 - bits; shift >= 0; shift -= bits) {
					pixels[x++] = colors[(v >> shift) & mask];
				}
			}
			break;
		}
	}
}

/* extends the changed area by the difference of two rows */
static void ExtendQuietArea(const uint8_t *a, const uint8_t *b,
	int rowBytes, int depth, int y)
{
	int first = 0;
	int last = rowBytes - 1;

	while ((first < rowBytes) && (a[first] == b[first])) {
		++first;
	}
	if (first == rowBytes) {
		return;
	}
	while (a[last] == b[last]) {
		--last;
	}

	int left = first * 8 + __builtin_clz(
		(unsigned int)(a[first] ^ b[first]) << 24);
	int right = last * 8 + 8 - __builtin_ctz(
		(unsigned int)(a[last] ^ b[last]));
	left >>= depth;
	right = (right + (1 << depth) - 1) >> depth;

	if (left < quietLeft) {
		quietLeft = left;
	}
	if (right > quietRight) {
		quietRight = right;
	}
	if (y < quietTop) {
		quietTop = y;
	}
	if (y >= quietBottom) {
		quietBottom = y + 1;
	}
}

bool HostUpdateScreen(const unsigned char *screen, bool color,
	const HostPalette *palette, bool paletteChanged)
{
	int width = HostMachine.width;
	int height = HostMachine.height;
	int depth = color ? HostMachine.depth : 0;
	int rowBytes = (width << depth) / 8;
	bool all = paletteChanged || (color != previousColor);
	bool changed = false;

	if (all) {
		if (color && (depth < 4)) {
			for (int i = 0; i < (1 << (1 << depth)); ++i) {
				colors[i] = 0xFF000000
					| ((uint32_t)(palette->red[i] >> 8) << 16)
					| ((uint32_t)(palette->green[i] >> 8) << 8)
					| (palette->blue[i] >> 8);
			}
		} else {
			colors[0] = 0xFFFFFFFF;
			colors[1] = 0xFF000000;
		}
		previousColor = color;
	}

	for (int y = 0; y < height; ++y) {
		const uint8_t *source = screen + (size_t)y * (size_t)rowBytes;
		uint8_t *previous = previousScreen + (size_t)y * (size_t)rowBytes;

		if (all || (0 != memcmp(source, previous, (size_t)rowBytes))) {
			if (! changed) {
				changed = true;
				os_unfair_lock_lock(&frameLock);
			}
			ConvertRow(source, framePixels + (size_t)y * (size_t)width,
				width, depth);
			ExtendQuietArea(source, previous, rowBytes, depth, y);
			memcpy(previous, source, (size_t)rowBytes);
		}
	}
	if (changed) {
		os_unfair_lock_unlock(&frameLock);
		atomic_fetch_add(&frameNumber, 1);
	}

	if (((quietRight - quietLeft) > 1) || ((quietBottom - quietTop) > 32)) {
		ResetQuietArea();
		return true;
	}
	return false;
}

uint64_t EmulatorFrameNumber(void)
{
	return atomic_load(&frameNumber);
}

bool EmulatorCopyFrame(void *pixels, size_t bytesPerRow, int width,
	int height)
{
	bool fits;

	os_unfair_lock_lock(&frameLock);
	fits = (NULL != framePixels) && (width == frameWidth)
		&& (height == frameHeight);
	if (fits) {
		for (int y = 0; y < height; ++y) {
			memcpy((char *)pixels + (size_t)y * bytesPerRow,
				framePixels + (size_t)y * (size_t)width,
				(size_t)width * 4);
		}
	}
	os_unfair_lock_unlock(&frameLock);
	return fits;
}

/* --- sound --- */

/*
	The core writes 370 samples per tick, the audio thread reads them. Each
	position is only written by one of the two threads.
*/
#define SoundBufferSize 8192 /* must be a power of 2 */
#define SamplesPerTick 370
#define MaxSoundDelay (5 * SamplesPerTick)
#define SoundPreroll (2 * SamplesPerTick)

static uint8_t soundBuffer[SoundBufferSize];
static _Atomic unsigned int soundIn = 0;
static _Atomic unsigned int soundOut = 0;
/* only used by the audio thread */
static bool soundPlaying = false;
static float lastSample = 0;

void HostWriteSound(const unsigned char *samples, unsigned int count)
{
	unsigned int in = atomic_load_explicit(&soundIn, memory_order_relaxed);
	unsigned int out = atomic_load_explicit(&soundOut, memory_order_acquire);

	/* the emulated Mac is ahead: skip samples instead of adding a delay */
	if ((in - out) + count > MaxSoundDelay) {
		return;
	}
	for (unsigned int i = 0; i < count; ++i) {
		soundBuffer[(in + i) % SoundBufferSize] = samples[i];
	}
	atomic_store_explicit(&soundIn, in + count, memory_order_release);
}

void EmulatorReadSound(float *samples, uint32_t count)
{
	unsigned int in = atomic_load_explicit(&soundIn, memory_order_acquire);
	unsigned int out = atomic_load_explicit(&soundOut, memory_order_relaxed);
	uint32_t i = 0;

	if (! soundPlaying && ((in - out) >= SoundPreroll)) {
		soundPlaying = true;
	}
	if (soundPlaying) {
		for ( ; (i < count) && (out != in); ++i, ++out) {
			lastSample = ((float)soundBuffer[out % SoundBufferSize] - 128)
				/ 128;
			samples[i] = lastSample;
		}
		atomic_store_explicit(&soundOut, out, memory_order_release);
		if (i < count) {
			soundPlaying = false;
		}
	}
	/* fade out instead of a click */
	for ( ; i < count; ++i) {
		lastSample *= 0.995f;
		samples[i] = lastSample;
	}
}

/* --- restart --- */

void HostDidRestart(void)
{
	if (NULL != callbacks.restarted) {
		callbacks.restarted(callbacks.context);
	}
}

/* --- clipboard --- */

/* returns false if the text has not changed */
static bool SetClipboard(const uint8_t *text, size_t length)
{
	bool changed;

	os_unfair_lock_lock(&clipboardLock);
	changed = (0 != length) && ((NULL == clipboardText)
		|| (length != clipboardLength)
		|| (0 != memcmp(text, clipboardText, length)));
	if (changed) {
		free(clipboardText);
		clipboardText = malloc(length);
		clipboardLength = 0;
		if (NULL != clipboardText) {
			memcpy(clipboardText, text, length);
			clipboardLength = length;
		}
		atomic_fetch_add(&clipboardNumber, 1);
	}
	os_unfair_lock_unlock(&clipboardLock);
	return changed;
}

void EmulatorSetClipboard(const uint8_t *text, size_t length)
{
	(void) SetClipboard(text, length);
}

unsigned int HostClipboardNumber(void)
{
	return atomic_load(&clipboardNumber);
}

unsigned char *HostClipboardText(size_t *length)
{
	uint8_t *text = NULL;

	os_unfair_lock_lock(&clipboardLock);
	if (NULL != clipboardText) {
		text = malloc(clipboardLength);
	}
	if (NULL != text) {
		memcpy(text, clipboardText, clipboardLength);
		*length = clipboardLength;
	}
	os_unfair_lock_unlock(&clipboardLock);
	return text;
}

static unsigned char *PasteText(bool isPasting, size_t *length)
{
	return (NULL == callbacks.pasteText)
		? NULL : callbacks.pasteText(callbacks.context, isPasting, length);
}

unsigned char *HostPasteText(size_t *length)
{
	return PasteText(true, length);
}

void HostUpdateClipboard(bool isPasting)
{
	static unsigned int lastTick = 0;
	size_t length = 0;

	if (! isPasting && ((tickCount - lastTick) < 15)) {
		return;
	}
	lastTick = tickCount;

	uint8_t *text = PasteText(isPasting, &length);

	if (NULL != text) {
		(void) SetClipboard(text, length);
		free(text);
	}
}

void HostCopyText(const unsigned char *text, size_t length, bool isCopying)
{
	/* programs put the same text again when they become inactive */
	bool changed = SetClipboard(text, length);

	if ((changed || isCopying) && (NULL != callbacks.copyText)) {
		callbacks.copyText(callbacks.context, text, length);
	}
}

/* --- running --- */

EmulatorResult EmulatorRun(const EmulatorConfiguration *configuration,
	const void *rom, size_t romSize, const EmulatorCallbacks *newCallbacks)
{
	const ModelInfo *info = Model(configuration->model);
	const MemoryBanks *banks = NULL;
	EmulatorResult result;
	bool busy;

	pthread_mutex_lock(&requestLock);
	busy = running;
	if (! busy) {
		running = true;
	}
	pthread_mutex_unlock(&requestLock);
	if (busy) {
		return EmulatorResultAlreadyRunning;
	}

	callbacks = *newCallbacks;
	for (int i = 0; i < MaxDrives; ++i) {
		disks[i].file = -1;
	}

	for (int i = 0; (NULL != info) && (i < info->bankCount); ++i) {
		if (info->banks[i].bankA + info->banks[i].bankB
			== configuration->ramSize)
		{
			banks = &info->banks[i];
		}
	}
	if ((NULL == banks)
		|| ! VideoMemory(info, configuration->screenWidth,
			configuration->screenHeight, configuration->bitsPerPixel,
			&HostMachine.videoMemory))
	{
		result = EmulatorResultInvalidConfiguration;
	} else if (! EmulatorROMFits(configuration->model, rom, romSize)) {
		result = EmulatorResultInvalidROM;
	} else {
		HostMachine.ramBankA = banks->bankA;
		HostMachine.ramBankB = banks->bankB;
		HostMachine.width = configuration->screenWidth;
		HostMachine.height = configuration->screenHeight;
		HostMachine.depth = DepthForBits(configuration->bitsPerPixel);
		testTicks = configuration->testTicks;

		if (! PrepareScreen()) {
			result = EmulatorResultOutOfMemory;
		} else {
			tickCount = 0;
			RestartTime();
			info->core->run(rom);
			result = EmulatorResultPoweredOff;
		}
	}

	CloseDisks();
	ReleaseMemory();
	free(previousScreen);
	previousScreen = NULL;

	pthread_mutex_lock(&requestLock);
	if (stopRequested && (EmulatorResultPoweredOff == result)) {
		result = EmulatorResultStopped;
	}
	running = false;
	pthread_mutex_unlock(&requestLock);
	return result;
}
