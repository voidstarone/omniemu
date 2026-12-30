// SPDX-FileCopyrightText: Copyright 2026 Tom Lee
// SPDX-License-Identifier: GPL-3.0-only

.macro embed name, path
.globl _embedded_\name
.globl _embedded_\name\()_end
_embedded_\name:
.incbin "\path"
_embedded_\name\()_end:
.byte 0
.endm

.const_data
embed sound_start, "mia/Firmware/Super Famicom/ipl.rom"
embed games, "mia/Database/Super Famicom.bml"
embed boards, "mia/Database/Super Famicom Boards.bml"
