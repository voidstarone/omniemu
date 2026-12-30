// SPDX-FileCopyrightText: Copyright 2026 OmniEmu
// SPDX-License-Identifier: MPL-2.0

#include "omniemu/LinkedCemu.h"

#include <mach-o/dyld.h>

#include "Cafe/HW/Latte/Core/LatteOverlay.h"
#include "Cafe/HW/Latte/Renderer/Metal/MetalRenderer.h"
#include "Cafe/TitleList/TitleList.h"
#include "config/ActiveSettings.h"
#include "config/CemuConfig.h"
#include "config/NetworkSettings.h"
#include "omniemu/ConsoleStorage.h"
#include "omniemu/LinkAudio.h"
#include "omniemu/LinkPictureTarget.h"
#include "omniemu/PlayerWatch.h"
#include "omniemu/Seats.h"
#include "omniemu/TitleLauncher.h"
#include "util/helpers/helpers.h"

// main.cpp
void CemuCommonInit();

namespace OmniEmu
{
	namespace
	{
		constexpr std::chrono::seconds LongestGoodbye{2};

		fs::path ProgramPath()
		{
			uint32 size = 0;
			_NSGetExecutablePath(nullptr, &size);
			std::string path(size, '\0');
			_NSGetExecutablePath(path.data(), &size);
			return fs::canonical(path.c_str());
		}
	} // namespace

	void LinkedCemu::Run(const fs::path& game)
	{
		std::thread(&LinkedCemu::Watch, this).detach();
		if (const auto problem = Prepare(game))
		{
			cemuLog_log(LogType::Force, "{}: {}", _pathToUtf8(game), *problem);
			m_link.SetError(*problem);
			m_link.stage = Stage::Failed;
			_Exit(1);
		}
		CafeRecreateCanvas();
		CafeSystem::LaunchForegroundTitle();
		m_link.stage = Stage::Running;
		while (true)
			pause();
	}

	std::optional<std::string> LinkedCemu::Prepare(const fs::path& game)
	{
		if (auto problem = SetFolders())
			return problem;
		if (auto problem = MakeConsoleStorage(ActiveSettings::GetMlcPath()))
			return problem;

		GetConfigHandle().SetFilename(ActiveSettings::GetConfigPath("settings.xml").generic_wstring());
		if (!GetConfigHandle().Load())
			GetConfigHandle().Save();
		NetworkConfig::LoadOnce();
		ActiveSettings::Init();
		LatteOverlay_init();
		CemuCommonInit(); // reads the settings again

		ApplySettings();
		ConnectAudio();
		CafeSystem::SetImplementation(this);
		const fs::path updates = ActiveSettings::GetUserDataPath("updates");
		fs::create_directories(updates);
		CafeTitleList::AddScanPath(updates);
		CafeTitleList::Refresh();
		return PrepareTitle(game);
	}

	/// Cemu's files go in the working directory, which the player chose. What
	/// came with the program is beside it.
	std::optional<std::string> LinkedCemu::SetFolders() const
	{
		const fs::path program = ProgramPath();
		const fs::path home = fs::current_path();
		std::set<fs::path> failed;
		ActiveSettings::SetPaths(true, program, home, home, home, program.parent_path(), failed);
		if (!failed.empty())
			return fmt::format("Cannot write to {}", _pathToUtf8(home));
		return {};
	}

	/// For this run only: the settings file keeps what it says.
	void LinkedCemu::ApplySettings() const
	{
		auto& config = GetConfig();
		config.console_language = static_cast<CafeConsoleLanguage>(m_link.settings.language);
		config.async_compile = m_link.settings.async_shaders != 0;
		config.graphic_api = kMetal;
		config.notification.controller_profiles = false;
	}

	void LinkedCemu::ConnectAudio()
	{
		IAudioAPI::SetDeviceFactory([this](IAudioAPI::AudioType type, sint32 rate, sint32 channels, sint32 samplesPerBlock, sint32 bitsPerSample) -> AudioAPIPtr {
			if (rate != SampleRate || bitsPerSample != 16)
				return {};
			switch (type)
			{
			case IAudioAPI::TV:
				return std::make_unique<LinkAudio>(m_link.tv_audio, channels, samplesPerBlock);
			case IAudioAPI::Gamepad:
				return std::make_unique<LinkAudio>(m_link.gamepad_audio, channels, samplesPerBlock);
			default:
				return {};
			}
		});
	}

	/// Also when a game starts another: the renderer ends with the first.
	void LinkedCemu::CafeRecreateCanvas()
	{
		auto renderer = std::make_unique<MetalRenderer>();
		auto* device = renderer->GetDevice();
		renderer->SetPresentTarget(std::make_unique<LinkPictureTarget<TVExchange>>(device, m_link.tv_picture, m_link.screens, ScreenTV), true);
		renderer->SetPresentTarget(std::make_unique<LinkPictureTarget<GamePadExchange>>(device, m_link.gamepad_picture, m_link.screens, ScreenGamePad), false);
		g_renderer = std::move(renderer);
	}

	void LinkedCemu::CafePPCProcessExit()
	{
		m_hasGameEnded = true;
	}

	void LinkedCemu::Watch()
	{
		SetThreadName("OmniEmu_watch");
		std::optional<Seats> seats;
		PlayerWatch(m_link).Run([this, &seats] {
			if (m_hasGameEnded)
				_Exit(0);
			if (m_link.stage != Stage::Running)
				return;
			if (!seats)
				seats.emplace(m_link);
			seats->Update();
		});
		Leave();
	}

	/// Lets the game's files be closed, but not for long.
	void LinkedCemu::Leave()
	{
		std::thread([] {
			std::this_thread::sleep_for(LongestGoodbye);
			_Exit(0);
		}).detach();
		if (m_link.stage == Stage::Running)
			CafeSystem::Shutdown();
		_Exit(0);
	}
} // namespace OmniEmu
