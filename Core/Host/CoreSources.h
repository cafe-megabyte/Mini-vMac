/*
	CoreSources.h

	All sources of a core in one compilation unit. With AllFiles defined,
	everything in them is static. Included by Core128K.c, CorePlus.c and
	CoreII.c after the configuration of the model.

	You can redistribute this file and/or modify it under the terms
	of version 2 of the GNU General Public License as published by
	the Free Software Foundation. See LICENSE.txt.
*/

#include "MYOSGLUE.h"
#include "ENDIANAC.h"
#include "GLOBGLUE.h"

/* --- variables that the original declares in COMOSGLU.h --- */

GLOBALVAR ui3p ROM = nullpr;

GLOBALVAR ui5b vSonyWritableMask = 0;
GLOBALVAR ui5b vSonyInsertedMask = 0;

GLOBALVAR ui5b OnTrueTime = 0;
GLOBALVAR ui5b CurMacDateInSeconds = 0;
#if CurEmMd >= kEmMd_Plus
GLOBALVAR ui5b CurMacLatitude = 0;
GLOBALVAR ui5b CurMacLongitude = 0;
#endif
GLOBALVAR ui5b CurMacDelta = 0;

GLOBALVAR blnr UseColorMode = falseblnr;
GLOBALVAR blnr ColorModeWorks = falseblnr;
GLOBALVAR blnr ColorMappingChanged = falseblnr;
GLOBALVAR ui4r CLUT_reds[CLUT_maxsize];
GLOBALVAR ui4r CLUT_greens[CLUT_maxsize];
GLOBALVAR ui4r CLUT_blues[CLUT_maxsize];

GLOBALVAR blnr EmVideoDisable = falseblnr;
GLOBALVAR si3b EmLagTime = 0;

GLOBALVAR blnr ForceMacOff = falseblnr;
GLOBALVAR blnr WantMacInterrupt = falseblnr;
GLOBALVAR blnr WantMacReset = falseblnr;
GLOBALVAR ui3b SpeedValue = 0;
GLOBALVAR blnr WantNotAutoSlow = falseblnr;
GLOBALVAR blnr RestsWhenIdle = trueblnr;

GLOBALVAR ui4b CurMouseV = 0;
GLOBALVAR ui4b CurMouseH = 0;

GLOBALVAR ui5r QuietTime = 0;
GLOBALVAR ui5r QuietSubTicks = 0;

/* --- headers in the order in which the original includes them --- */

#include "M68KITAB.h"
#include "MINEM68K.h"
#include "VIAEMDEV.h"
#if EmVIA2
#include "VIA2EMDV.h"
#endif
#include "IWMEMDEV.h"
#include "SCCEMDEV.h"
#include "RTCEMDEV.h"
#include "ROMEMDEV.h"
#include "SCSIEMDV.h"
#include "SONYEMDV.h"
#include "SCRNEMDV.h"
#if EmVidCard
#include "VIDEMDEV.h"
#endif
#if EmClassicKbrd
#include "KBRDEMDV.h"
#else
#include "ADBEMDEV.h"
#endif
#if EmASC
#include "ASCEMDEV.h"
#else
#include "SNDEMDEV.h"
#endif
#include "MOUSEMDV.h"

/* --- GuestCalls.h --- */

FORWARDFUNC blnr GuestTrap(void);
FORWARDPROC GuestReset(void);

/* --- sources --- */

#include "GLOBGLUE.c"
#include "M68KITAB.c"
#include "VIAEMDEV.c"
#if EmVIA2
#include "VIA2EMDV.c"
#endif
#include "IWMEMDEV.c"
#include "SCCEMDEV.c"
#include "RTCEMDEV.c"
#include "ROMEMDEV.c"
#include "SCSIEMDV.c"
#include "SONYEMDV.c"
#include "SCRNEMDV.c"
#if EmVidCard
#include "VIDEMDEV.c"
#endif
#if EmClassicKbrd
#include "KBRDEMDV.c"
#else
#include "ADBEMDEV.c"
#endif
#if EmASC
#include "ASCEMDEV.c"
#else
#include "SNDEMDEV.c"
#endif
#include "MOUSEMDV.c"
#include "MINEM68K.c"
#include "GuestTiming.h"
#include "GuestIdle.h"
#include "GuestCalls.h"
#include "PROGMAIN.c"

#include "CoreGlue.h"
