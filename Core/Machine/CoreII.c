/*
	CoreII.c

	The emulator core for the Macintosh II.

	You can redistribute this file and/or modify it under the terms
	of version 2 of the GNU General Public License as published by
	the Free Software Foundation. See LICENSE.txt.
*/

#include <stdlib.h>
#include <string.h>

#define AllFiles 1
#define CoreName CoreII

/* own sections for the variables, see RunCore */
#define CoreStateStart "section$start$__DATA$__stateII"
#define CoreStateEnd "section$end$__DATA$__stateII"
#define CoreDataStart "section$start$__DATA$__dataII"
#define CoreDataEnd "section$end$__DATA$__dataII"

#include "Host.h"

#pragma clang section bss="__DATA,__stateII" data="__DATA,__dataII"

#include "SYSDEPNS.h"
#include "MachineConfigII.h"
#include "CoreSources.h"
