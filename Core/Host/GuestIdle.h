/*
	GuestIdle.h

	Mac OS never puts the processor to sleep. While it waits, it asks again
	and again whether there is something to do, above the original speed
	thousands of times in each tick. So the extra time of a tick ends early
	when the emulated Mac only waits:

	- if it calls OSEventAvail again and again from the same place, with
	  hardly any instructions in between. MultiFinder and System 7 do this
	  when all programs are waiting.
	- if the system calls SynchIdleTime, and for half a second there was no
	  input, no access to a disk and no change on the screen. System 7 calls
	  it each time a program asks for an event and there is none, also if
	  the program works between two of these calls. So the call alone does
	  not mean that there is nothing to do.

	The next tick starts with full speed again.

	Part of each core, included by CoreSources.h.

	You can redistribute this file and/or modify it under the terms
	of version 2 of the GNU General Public License as published by
	the Free Software Foundation. See LICENSE.txt.
*/

#define trapOSEventAvail 0xA030
#define trapSynchIdleTime 0xABF7

/* as many calls in at most as many sub ticks */
#define kIdleCalls 8
#define kIdleQuietTicks 30

LOCALVAR blnr GuestIsIdle = falseblnr;
LOCALVAR int IdleCalls = 0;
LOCALVAR ui5r IdleSubTicks = 0; /* since the first of these calls */
LOCALVAR CPTR IdlePC = 0;
LOCALVAR CPTR IdleStack = 0;

LOCALPROC GuestIdleBeginTick(void)
{
	GuestIsIdle = falseblnr;
	IdleCalls = 0;
}

/* called for each part of the extra time */
LOCALPROC GuestIdleBeginSubTick(void)
{
	++IdleSubTicks;
}

LOCALPROC GuestIdleTrap(ui4r trap)
{
	if (trapSynchIdleTime == trap) {
		if (QuietTime >= kIdleQuietTicks) {
			GuestIsIdle = trueblnr;
		}
	} else if ((trapOSEventAvail == trap) && IsExtraTime) {
		CPTR pc = m68k_getpc();
		CPTR stack = m68k_areg(7);

		if ((0 == IdleCalls) || (IdlePC != pc) || (IdleStack != stack)
			|| (IdleSubTicks > kIdleCalls))
		{
			IdlePC = pc;
			IdleStack = stack;
			IdleCalls = 0;
			IdleSubTicks = 0;
		}
		if (++IdleCalls >= kIdleCalls) {
			GuestIsIdle = trueblnr;
		}
	}
}
