//A chip that is played without the program that was in it, by bsnes' code.

struct StandIn {
  std::unique_ptr<chips::Chip> chip;

  auto load(string name) -> bool;
  auto unload() -> void;
  auto power() -> void;

  auto read(n24 address, n8 data) -> n8;
  auto write(n24 address, n8 data) -> void;

  auto serialize(serializer&) -> void;
};

extern StandIn standIn;
