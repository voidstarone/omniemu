StandIn standIn;

auto StandIn::load(string name) -> bool {
  chip = chips::Make((const char*)name, {
    .read = [](u32 address) -> u8 { return bus.read(address, cpu.r.mdr); },
    .open_bus = [] -> u8 { return cpu.r.mdr; },
  });
  return (bool)chip;
}

auto StandIn::unload() -> void {
  chip.reset();
}

auto StandIn::power() -> void {
  chip->Power();
}

auto StandIn::read(n24 address, n8 data) -> n8 {
  return chip->Read(address, data);
}

auto StandIn::write(n24 address, n8 data) -> void {
  chip->Write(address, data);
}

auto StandIn::serialize(serializer& s) -> void {
  chip->Visit([&](void* data, size_t size) {
    s(std::span<u8>{(u8*)data, size});
  });
}
