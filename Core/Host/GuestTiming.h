/*
	GuestTiming.h

	Above the original speed, the additional instructions run in extra time,
	in which the timers of the emulated Mac stand still. Otherwise music and
	animations would become faster, too. But if the emulated Mac measures how
	fast its processor is, it gets a result that is much too large, or a time
	of 0, and divides by it. So the timers go on during such a measurement:

	- from a reset to the first trap. The ROM of the Macintosh II counts how
	  many loops fit in a millisecond.
	- if a program starts a task of the Time Manager with all interrupts
	  turned off, until it turns them on again. System 7.5 does this when it
	  is restarted.

	Part of each core, included by CoreSources.h.

	You can redistribute this file and/or modify it under the terms
	of version 2 of the GNU General Public License as published by
	the Free Software Foundation. See LICENSE.txt.
*/

#define trapPrimeTime 0xA05A
#define osTrapFlags 0x0700

/* the interrupts of the hardware have lower priorities */
#define kAllInterruptsOff 6

LOCALVAR blnr GuestIsStarting = trueblnr;
LOCALVAR blnr GuestIsMeasuring = falseblnr;
LOCALVAR blnr IsExtraTime = falseblnr;
LOCALVAR blnr TimersArePaused = falseblnr;

LOCALPROC GuestUpdateTimers(void)
{
	blnr pause;

	if (V_regs.intmask < kAllInterruptsOff) {
		GuestIsMeasuring = falseblnr;
	}
	pause = IsExtraTime && ! GuestIsStarting && ! GuestIsMeasuring;
	if (pause == TimersArePaused) {
		return;
	}
	TimersArePaused = pause;
	if (pause) {
		VIA1_ExtraTimeBegin();
#if EmVIA2
		VIA2_ExtraTimeBegin();
#endif
	} else {
		VIA1_ExtraTimeEnd();
#if EmVIA2
		VIA2_ExtraTimeEnd();
#endif
	}
}

/* called for each part of the extra time, and at its end */
LOCALPROC GuestSetExtraTime(blnr isExtraTime)
{
	IsExtraTime = isExtraTime;
	GuestUpdateTimers();
}

LOCALPROC GuestTimingTrap(ui4r trap)
{
	GuestIsStarting = falseblnr;
	if ((trapPrimeTime == (trap & ~ osTrapFlags))
		&& (V_regs.intmask >= kAllInterruptsOff))
	{
		GuestIsMeasuring = trueblnr;
		GuestUpdateTimers();
	}
}

LOCALPROC GuestTimingReset(void)
{
	GuestIsStarting = trueblnr;
	GuestIsMeasuring = falseblnr;
}
