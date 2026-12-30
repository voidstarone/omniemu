auto LightGun::Aim::load(Node::Peripheral node, string prefix) -> void {
  x = node->append<Node::Input::Axis>(string{prefix, "X"});
  y = node->append<Node::Input::Axis>(string{prefix, "Y"});
}

auto LightGun::Aim::poll() -> void {
  platform->input(x);
  platform->input(y);
}

//what the counters show when the gun has seen the beam on this line
auto LightGun::scanline(u32 line) -> maybe<n16> {
  auto gun = aim();
  if(!gun) return nothing;
  if(line == 0) gun->poll();
  if(gun->x->value() < 0 || gun->y->value() < 0) return nothing;

  auto late = delay();
  u32 y = gun->y->value() * vdp.screenHeight() >> 16;
  if(line != (y > late.lines ? y - late.lines : 0)) return nothing;

  //the counter leaves out a part of the time between two lines
  const bool wide = vdp.h40();
  const u32 last = wide ? 0xb6 : 0x93;
  const u32 next = wide ? 0xe4 : 0xe9;
  const u32 count = last + 1 + 0x100 - next;
  const double width = wide ? 160 : 128;
  u32 step = gun->x->value() / 65536.0 * width * late.pace + late.steps * width / 160;
  step %= count;
  return n16(line << 8 | (step <= last ? step : next + step - last - 1));
}

//

Menacer::Menacer(Node::Port parent) {
  node = parent->append<Node::Peripheral>("Menacer");

  gun.load(node);
  trigger = node->append<Node::Input::Button>("Trigger");
  b       = node->append<Node::Input::Button>("B");
  c       = node->append<Node::Input::Button>("C");
  start   = node->append<Node::Input::Button>("Start");
}

auto Menacer::poll() -> void {
  platform->input(trigger);
  platform->input(b);
  platform->input(c);
  platform->input(start);
}

//all low without a request for the buttons, which is how games find the gun
auto Menacer::readData() -> Data {
  return {buttons | 0x30, 0x3f};
}

auto Menacer::writeData(n8 data) -> void {
  //the receiver is reset by a low TR: long for the buttons, short for the next light
  n1 released = data.bit(5);
  if(reset && !released) {
    buttons = 0;
    if(data.bit(4)) {
      poll();
      buttons.bit(0) = b->value();
      buttons.bit(1) = trigger->value();
      buttons.bit(2) = c->value();
      buttons.bit(3) = start->value();
    }
  }
  reset = released;
}

auto Menacer::aim() -> maybe<Aim&> {
  return gun;
}

//the gun counts eight lit lines before it answers, by infrared light. Each game
//allows for that in its own way.
auto Menacer::delay() const -> Delay {
  const double pace = 290.0 / 320.0;
  if(!vdp.counterLatch()) return {0x84, 8, pace};  //T2: The Arcade Game
  if(cartridge.node && cartridge.title().ifind("Body Count")) return {0x44, 16, pace};
  return {0x52, 0, pace};
}

//

Justifiers::Justifiers(Node::Port parent) {
  node = parent->append<Node::Peripheral>("Justifiers");

  for(u32 index : range(2)) {
    auto& gun = guns[index];
    string prefix{"Player ", 1 + index, ": "};
    gun.aim.load(node, prefix);
    gun.trigger = node->append<Node::Input::Button>(string{prefix, "Trigger"});
    gun.start   = node->append<Node::Input::Button>(string{prefix, "Start"});
  }
}

auto Justifiers::poll() -> void {
  for(auto& gun : guns) {
    platform->input(gun.trigger);
    platform->input(gun.start);
  }
}

auto Justifiers::readData() -> Data {
  n8 data = 0x30;
  if(disabled) {
    //what games find the guns by
    data.bit(0,1) = th ? 0 : 3;
  } else {
    data.bit(0) = !guns[selected].trigger->value();
    data.bit(1) = !guns[selected].start->value();
  }
  return {data, 0x3f};
}

auto Justifiers::writeData(n8 data) -> void {
  disabled = data.bit(4);
  selected = data.bit(5);
  th       = data.bit(6);
}

auto Justifiers::aim() -> maybe<Aim&> {
  if(disabled) return nothing;
  return guns[selected].aim;
}

auto Justifiers::delay() const -> Delay {
  if(!vdp.counterLatch()) return {0, 0, 1.0};  //Lethal Enforcers
  return {0x18 * 160 / 128, 0, 1.0};            //Lethal Enforcers II
}
