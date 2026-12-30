#ifndef XENIA_CPU_CONSOLE_KEYS_H_
#define XENIA_CPU_CONSOLE_KEYS_H_

#include <array>
#include <cstdint>
#include <filesystem>
#include <optional>

namespace xe {
namespace cpu {

// The keys retail consoles decrypt programs with. They are not in this
// program: the user brings them in a text file with one key of 32 hexadecimal
// digits per line, and they are known by their hashes.
class ConsoleKeys {
 public:
  static ConsoleKeys& shared();

  // Text after a '#' or ';' is a comment. A missing file has no keys.
  void Load(const std::filesystem::path& file);

  // Null while the user has not brought them. The first is for all but the
  // earliest games.
  const uint8_t* xex2() const { return xex2_ ? xex2_->data() : nullptr; }
  const uint8_t* xex1() const { return xex1_ ? xex1_->data() : nullptr; }

  // Whether a program could not be read, and the user has not brought the key
  // most of them need.
  bool is_missed() const { return is_missed_; }
  void NoteUnreadable() { is_missed_ |= !xex2_; }

 private:
  using Key = std::array<uint8_t, 16>;

  std::optional<Key> xex1_;
  std::optional<Key> xex2_;
  bool is_missed_ = false;
};

}  // namespace cpu
}  // namespace xe

#endif  // XENIA_CPU_CONSOLE_KEYS_H_
