#include "xenia/cpu/console_keys.h"

#include <algorithm>
#include <cctype>
#include <fstream>
#include <string>

#include "third_party/crypto/sha256.h"

namespace xe {
namespace cpu {

namespace {

constexpr char kXex1Hash[] =
    "0319110bc9489692b500dc9c4cf7ff1c858118f79e76253a645b98e27d5d7279";
constexpr char kXex2Hash[] =
    "a0bd3f5f56adf2b0238a2702c0c0cd8548fb34b3dc19345943dc011010723fe4";

std::string HexDigits(std::string line) {
  line.resize(std::min(line.find_first_of("#;"), line.size()));
  std::erase_if(line, [](unsigned char c) { return std::isspace(c); });
  for (const unsigned char c : line) {
    if (!std::isxdigit(c)) {
      return {};
    }
  }
  return line;
}

}  // namespace

ConsoleKeys& ConsoleKeys::shared() {
  static ConsoleKeys keys;
  return keys;
}

void ConsoleKeys::Load(const std::filesystem::path& file) {
  std::ifstream lines(file);
  for (std::string line; std::getline(lines, line);) {
    const std::string digits = HexDigits(line);
    Key key;
    if (digits.size() != key.size() * 2) {
      continue;
    }
    for (size_t i = 0; i < key.size(); ++i) {
      key[i] = uint8_t(std::stoul(digits.substr(i * 2, 2), nullptr, 16));
    }
    sha256::SHA256 sha;
    sha.add(key.data(), key.size());
    const std::string hash = sha.getHash();
    if (hash == kXex2Hash) {
      xex2_ = key;
    } else if (hash == kXex1Hash) {
      xex1_ = key;
    }
  }
}

}  // namespace cpu
}  // namespace xe
