/*
	CorePlus.c

	The emulator core for the Macintosh Plus.

	You can redistribute this file and/or modify it under the terms
	of version 2 of the GNU General Public License as published by
	the Free Software Foundation. See LICENSE.txt.
*/

#include <stdlib.h>
#include <string.h>

#define AllFiles 1
#define CoreName CorePlus

/* own sections for the variables, see RunCore */
#define CoreStateStart "section$start$__DATA$__statePlus"
#define CoreStateEnd "section$end$__DATA$__statePlus"
#define CoreDataStart "section$start$__DATA$__dataPlus"
#define CoreDataEnd "section$end$__DATA$__dataPlus"

#include "Host.h"

#pragma clang section bss="__DATA,__statePlus" data="__DATA,__dataPlus"

#include "SYSDEPNS.h"
#include "MachineConfigPlus.h"
#include "CoreSources.h"
