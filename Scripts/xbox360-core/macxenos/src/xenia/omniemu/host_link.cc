// Copyright 2026 OmniEmu
// SPDX-License-Identifier: BSD-3-Clause

#include "xenia/omniemu/host_link.h"

#include <fcntl.h>
#include <sys/mman.h>
#include <unistd.h>

#include <algorithm>
#include <cerrno>
#include <cstdio>
#include <cstdlib>
#include <cstring>

namespace xe {
namespace omniemu {

using ::omniemu::Link;

std::unique_ptr<HostLink> HostLink::Open() {
  const char* path = std::getenv(::omniemu::kLinkVariable);
  if (!path) {
    std::fprintf(stderr, "This program is started by its libretro core.\n");
    return nullptr;
  }
  const int file = open(path, O_RDWR | O_CLOEXEC);
  if (file < 0) {
    std::fprintf(stderr, "Cannot open the player's memory at %s: %s\n", path,
                 std::strerror(errno));
    return nullptr;
  }
  // Gone from the disk now, even if both processes crash. After HandOver the
  // path is a descriptor, which this leaves alone.
  unlink(path);
  void* memory =
      mmap(nullptr, sizeof(Link), PROT_READ | PROT_WRITE, MAP_SHARED, file, 0);
  if (memory == MAP_FAILED) {
    std::fprintf(stderr, "Cannot map the player's memory: %s\n",
                 std::strerror(errno));
    close(file);
    return nullptr;
  }
  auto* link = static_cast<Link*>(memory);
  if (link->magic != ::omniemu::kLinkMagic ||
      link->version != ::omniemu::kLinkVersion) {
    std::fprintf(stderr, "The player is of another version\n");
    munmap(memory, sizeof(Link));
    close(file);
    return nullptr;
  }
  // Left open by a program that this one replaced.
  for (auto& port : link->audio) {
    port.is_open.store(0, std::memory_order_release);
  }
  return std::unique_ptr<HostLink>(new HostLink(link, file));
}

bool HostLink::IsWanted() const {
  // A player that crashed leaves this process to another parent.
  return link_->should_quit.load(std::memory_order_acquire) == 0 &&
         getppid() == link_->player;
}

void HostLink::Explain(std::string_view reason) const {
  auto& text = link_->reason;
  const size_t length = std::min(reason.size(), text.size() - 1);
  std::memcpy(text.data(), reason.data(), length);
  text[length] = '\0';
  link_->has_reason.store(1, std::memory_order_release);
}

void HostLink::HandOver() const {
  fcntl(file_, F_SETFD, 0);
  const std::string path = "/dev/fd/" + std::to_string(file_);
  setenv(::omniemu::kLinkVariable, path.c_str(), 1);
}

}  // namespace omniemu
}  // namespace xe
