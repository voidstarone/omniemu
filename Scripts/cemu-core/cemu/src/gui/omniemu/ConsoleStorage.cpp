// SPDX-FileCopyrightText: Copyright 2026 OmniEmu
// SPDX-License-Identifier: MPL-2.0

// The same files as CemuApp::CreateDefaultMLCFiles makes for the windowed Cemu.

#include "omniemu/ConsoleStorage.h"

#include "Cemu/ncrypto/ncrypto.h"

namespace OmniEmu
{
	namespace
	{
		void WriteIfMissing(const fs::path& path, const std::function<void(std::ostream&)>& write)
		{
			if (fs::exists(path))
				return;
			std::ofstream file;
			file.exceptions(std::ios::failbit | std::ios::badbit);
			file.open(path);
			write(file);
		}

		void WriteLanguages(std::ostream& file)
		{
			for (const char* language : {"ja", "en", "fr", "de", "it", "es", "zh", "ko", "nl", "pt", "ru", "zh"})
				file << '"' << language << "\",\n";
		}

		void WriteCountries(std::ostream& file)
		{
			for (size_t i = 0; i < NCrypto::GetCountryCount(); ++i)
			{
				const std::string_view country = NCrypto::GetCountryAsString(static_cast<sint32>(i));
				if (country == "NN")
					file << "NULL,\n";
				else
					file << '"' << country << "\",\n";
			}
		}
	} // namespace

	std::optional<std::string> MakeConsoleStorage(const fs::path& mlc)
	{
		constexpr const char* Lists = "sys/title/0005001b/1005c000/content";
		constexpr std::array Folders{
			"usr/title/00050000", // games
			"usr/title/0005000c", // add-ons
			"usr/title/0005000e", // updates
			"usr/save/00050010/1004a000/user/common/db", // Mii Maker's, one per region
			"usr/save/00050010/1004a100/user/common/db",
			"usr/save/00050010/1004a200/user/common/db",
			Lists,
		};
		try
		{
			for (const char* folder : Folders)
				fs::create_directories(mlc / folder);
			WriteIfMissing(mlc / Lists / "language.txt", WriteLanguages);
			WriteIfMissing(mlc / Lists / "country.txt", WriteCountries);
		}
		catch (const std::exception& error)
		{
			return fmt::format("Cannot write to {}: {}", _pathToUtf8(mlc), error.what());
		}
		return {};
	}
} // namespace OmniEmu
