/*
	VIDEMDEV.h

	Copyright (C) 2008 Paul C. Pratt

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

EXPORTFUNC blnr Vid_Init(void);
#if cIncludeUnused
EXPORTFUNC ui4r Vid_Reset(void);
#endif
EXPORTPROC Vid_Update(void);

EXPORTPROC ExtnVideo_Access(CPTR p);
