/*
	Core128K.c

	The emulator core for the Macintosh 128K.

	You can redistribute this file and/or modify it under the terms
	of version 2 of the GNU General Public License as published by
	the Free Software Foundation. See LICENSE.txt.
*/

#include <stdlib.h>
#include <string.h>

#define AllFiles 1
#define CoreName Core128K

/* own sections for the variables, see RunCore */
#define CoreStateStart "section$start$__DATA$__state128K"
#define CoreStateEnd "section$end$__DATA$__state128K"
#define CoreDataStart "section$start$__DATA$__data128K"
#define CoreDataEnd "section$end$__DATA$__data128K"

#include "Host.h"

#pragma clang section bss="__DATA,__state128K" data="__DATA,__data128K"

#include "SYSDEPNS.h"
#include "MachineConfig128K.h"
#include "CoreSources.h"
