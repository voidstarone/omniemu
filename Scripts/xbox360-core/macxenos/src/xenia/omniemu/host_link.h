// Copyright 2026 OmniEmu
// SPDX-License-Identifier: BSD-3-Clause

#ifndef XENIA_OMNIEMU_HOST_LINK_H_
#define XENIA_OMNIEMU_HOST_LINK_H_

#include <memory>
#include <string>
#include <string_view>

#include "xenia/omniemu/link_layout.h"

namespace xe {
namespace omniemu {

// This process's end of the memory shared with the player.
class HostLink {
 public:
  // Nothing when there is no player, or it is of another version.
  static std::unique_ptr<HostLink> Open();

  ::omniemu::Link& memory() const { return *link_; }

  // False once the game should end: the player asked, or is gone.
  bool IsWanted() const;

  // Tells the player why the game ends.
  void Explain(std::string_view reason) const;

  // Lets a program that replaces this one, in the same process, open the link
  // through its environment.
  void HandOver() const;

 private:
  HostLink(::omniemu::Link* link, int file) : link_(link), file_(file) {}

  // Both for as long as the process lives.
  ::omniemu::Link* link_;
  int file_;
};

}  // namespace omniemu
}  // namespace xe

#endif  // XENIA_OMNIEMU_HOST_LINK_H_
