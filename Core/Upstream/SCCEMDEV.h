/*
	SCCEMDEV.h

	Copyright (C) 2004 Philip Cummins, Paul C. Pratt

	Changed in December 2026 for the Mac app Mini vMac, see Docs/Guide.md

	You can redistribute this file and/or modify it under the terms
	of version 2 of the GNU General Public License as published by
	the Free Software Foundation.  You should have received a copy
	of the license along with this file; see the file COPYING.

	This file is distributed in the hope that it will be useful,
	but WITHOUT ANY WARRANTY; without even the implied warranty of
	MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
	license for more details.
*/

#pragma once

EXPORTPROC SCC_Reset(void);

EXPORTFUNC ui5b SCC_Access(ui5b Data, blnr WriteMem, CPTR addr);

#if EmClassicKbrd
EXPORTFUNC blnr SCC_InterruptsEnabled(void);
#endif

#if EmLocalTalk
EXPORTPROC LocalTalkTick(void);
EXPORTFUNC int InitLocalTalk(void);
#endif
