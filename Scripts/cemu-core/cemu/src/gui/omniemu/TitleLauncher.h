// SPDX-FileCopyrightText: Copyright 2026 OmniEmu
// SPDX-License-Identifier: MPL-2.0

#pragma once

namespace OmniEmu
{
	/// Makes Cemu ready to run what is at `path`: a disc image, an archive, a
	/// title's folder or a program. Returns why it cannot, if so.
	std::optional<std::string> PrepareTitle(const fs::path& path);
} // namespace OmniEmu
