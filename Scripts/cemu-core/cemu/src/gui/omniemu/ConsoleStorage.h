// SPDX-FileCopyrightText: Copyright 2026 OmniEmu
// SPDX-License-Identifier: MPL-2.0

#pragma once

namespace OmniEmu
{
	/// Makes the folders and lists that games expect in the console's own
	/// storage. Returns what went wrong, if anything.
	std::optional<std::string> MakeConsoleStorage(const fs::path& mlc);
} // namespace OmniEmu
