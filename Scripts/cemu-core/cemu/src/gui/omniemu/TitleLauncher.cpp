// SPDX-FileCopyrightText: Copyright 2026 OmniEmu
// SPDX-License-Identifier: MPL-2.0

// MainWindow::FileLoad without its dialogs.

#include "omniemu/TitleLauncher.h"

#include "Cafe/CafeSystem.h"
#include "Cafe/TitleList/TitleList.h"

namespace OmniEmu
{
	namespace
	{
		using CafeSystem::PREPARE_STATUS_CODE;

		std::optional<std::string> Problem(PREPARE_STATUS_CODE status)
		{
			switch (status)
			{
			case PREPARE_STATUS_CODE::SUCCESS:
				return {};
			case PREPARE_STATUS_CODE::INVALID_RPX:
				return "The program is damaged";
			case PREPARE_STATUS_CODE::UNABLE_TO_MOUNT:
				return "The game's files cannot be read";
			}
			return "The game cannot be prepared";
		}

		std::string Problem(TitleInfo::InvalidReason reason)
		{
			switch (reason)
			{
			case TitleInfo::InvalidReason::NO_DISC_KEY:
				return "This game is encrypted, and OmniEmu does not have its keys: the console's common key and, for a disc image, the disc's own. Drag your keys.txt onto OmniEmu's library to add them";
			// title.tik and the XML files share one number in Cemu
			case TitleInfo::InvalidReason::NO_TITLE_TIK:
				return "The title is incomplete: title.tik, or the XML files in its code and meta folders, are missing or cannot be read";
			default:
				return "This is not a Wii U game, or it is damaged";
			}
		}

		std::optional<std::string> PrepareInstalled(const TitleInfo& title, const fs::path& path)
		{
			CafeTitleList::AddTitleFromPath(path);
			TitleId base;
			if (!CafeTitleList::FindBaseTitleId(title.GetAppTitleId(), base))
				return "This is an update or an add-on, and its game was not found";
			return Problem(CafeSystem::PrepareForegroundTitle(base));
		}
	} // namespace

	std::optional<std::string> PrepareTitle(const fs::path& path)
	{
		std::error_code error;
		if (!fs::exists(path, error))
			return "There is no such file";
		TitleInfo title{path};
		if (title.IsValid())
			return PrepareInstalled(title, path);
		if (DetermineCafeSystemFileType(path) == CafeTitleFileType::RPX)
			return Problem(CafeSystem::PrepareForegroundTitleFromStandaloneRPX(path));
		return Problem(title.GetInvalidReason());
	}
} // namespace OmniEmu
