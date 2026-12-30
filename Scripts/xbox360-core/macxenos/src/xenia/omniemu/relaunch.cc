// Copyright 2026 OmniEmu
// SPDX-License-Identifier: BSD-3-Clause

#include "xenia/omniemu/relaunch.h"

#include <fcntl.h>
#include <mach-o/dyld.h>
#include <unistd.h>

#include <algorithm>
#include <array>
#include <climits>
#include <string_view>

namespace xe {
namespace omniemu {

namespace {

constexpr std::array<std::string_view, 6> kTitleFlags{
    "--target=",       "--relaunch_module=", "--relaunch_package=",
    "--launch_flags=", "--launch_data=",     "--log_append=",
};

bool IsForOneTitle(const std::string& word) {
  return !word.starts_with("-") ||
         std::ranges::any_of(kTitleFlags, [&](std::string_view flag) {
           return word.starts_with(flag);
         });
}

// Keeps the game's sockets and files out of the next run.
void CloseFilesOnExec() {
  const int limit = getdtablesize();
  for (int file = STDERR_FILENO + 1; file < limit; ++file) {
    const int flags = fcntl(file, F_GETFD);
    if (flags >= 0 && !(flags & FD_CLOEXEC)) {
      fcntl(file, F_SETFD, flags | FD_CLOEXEC);
    }
  }
}

}  // namespace

void LaunchArguments::Relaunch(const HostLink& link,
                               const std::vector<std::string>& next) const {
  std::vector<std::string> words{words_.front()};
  std::copy_if(words_.begin() + 1, words_.end(), std::back_inserter(words),
               [](const std::string& word) { return !IsForOneTitle(word); });
  words.insert(words.end(), next.begin(), next.end());

  std::vector<char*> arguments;
  for (auto& word : words) {
    arguments.push_back(word.data());
  }
  arguments.push_back(nullptr);

  CloseFilesOnExec();
  link.HandOver();
  char program[PATH_MAX];
  uint32_t size = sizeof(program);
  if (_NSGetExecutablePath(program, &size) == 0) {
    execv(program, arguments.data());
  }
}

}  // namespace omniemu
}  // namespace xe
