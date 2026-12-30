// SPDX-FileCopyrightText: Copyright 2026 OmniEmu
// SPDX-License-Identifier: MPL-2.0

// Cemu's user interface when it has none: the libretro core that started it
// is its window.

#include "interface/WindowSystem.h"

#include <fcntl.h>
#include <sys/mman.h>
#include <unistd.h>

#include "config/LaunchSettings.h"
#include "omniemu/LinkedCemu.h"
#include "omniemu/link_layout.h"
#include "util/helpers/helpers.h"

namespace
{
	using namespace OmniEmu;

	WindowSystem::WindowInfo s_windowInfo{};
	Link* s_link = nullptr;

	Link* OpenLink()
	{
		const char* path = std::getenv(LinkVariable);
		if (!path)
			return nullptr;
		const int file = open(path, O_RDWR);
		if (file < 0)
			return nullptr;
		void* memory = mmap(nullptr, sizeof(Link), PROT_READ | PROT_WRITE, MAP_SHARED, file, 0);
		close(file);
		// Gone from the disk now, even if both processes crash.
		unlink(path);
		if (memory == MAP_FAILED)
			return nullptr;
		auto* link = static_cast<Link*>(memory);
		return link->magic == LinkMagic && link->version == LinkVersion ? link : nullptr;
	}
} // namespace

void WindowSystem::Create()
{
	SetThreadName("cemu");
	s_link = OpenLink();
	const auto game = LaunchSettings::GetLoadFile();
	if (!s_link || !game)
	{
		std::cerr << "This Cemu is a part of OmniEmu's Wii U core, and runs only for it." << std::endl;
		_Exit(1);
	}
	static LinkedCemu cemu(*s_link);
	cemu.Run(*game);
}

void WindowSystem::ShowErrorDialog(std::string_view message, std::string_view title, std::optional<ErrorCategory> category)
{
	cemuLog_log(LogType::Force, "{}{}{}", title, title.empty() ? "" : ": ", message);
	// The game goes on after those that have a category.
	if (s_link && !category)
		s_link->SetError(message);
}

WindowSystem::WindowInfo& WindowSystem::GetWindowInfo()
{
	return s_windowInfo;
}

void WindowSystem::GetWindowSize(int& w, int& h)
{
	w = TVExchange::PictureType::Width;
	h = TVExchange::PictureType::Height;
}

void WindowSystem::GetPadWindowSize(int& w, int& h)
{
	w = GamePadExchange::PictureType::Width;
	h = GamePadExchange::PictureType::Height;
}

void WindowSystem::GetWindowPhysSize(int& w, int& h)
{
	GetWindowSize(w, h);
}

void WindowSystem::GetPadWindowPhysSize(int& w, int& h)
{
	GetPadWindowSize(w, h);
}

double WindowSystem::GetWindowDPIScale()
{
	return 1.0;
}

double WindowSystem::GetPadDPIScale()
{
	return 1.0;
}

bool WindowSystem::IsPadWindowOpen()
{
	return true;
}

bool WindowSystem::IsKeyDown(uint32)
{
	return false;
}

bool WindowSystem::IsKeyDown(PlatformKeyCodes)
{
	return false;
}

std::string WindowSystem::GetKeyCodeName(uint32 key)
{
	return fmt::format("key_{}", key);
}

bool WindowSystem::InputConfigWindowHasFocus()
{
	return false;
}

bool WindowSystem::IsFullScreen()
{
	return true;
}

void WindowSystem::UpdateWindowTitles(bool, bool, double) {}
void WindowSystem::NotifyGameLoaded() {}
void WindowSystem::NotifyGameExited() {}
void WindowSystem::RefreshGameList() {}
void WindowSystem::CaptureInput(const ControllerState&, const ControllerState&) {}
