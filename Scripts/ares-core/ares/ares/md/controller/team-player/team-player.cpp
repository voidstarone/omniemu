TeamPlayer::TeamPlayer(Node::Port parent, Pads kind) : kind(kind) {
  node = parent->append<Node::Peripheral>("Team Player");

  for(u32 index : range(4)) {
    auto& pad = pads[index];
    auto button = [&](string name) {
      return node->append<Node::Input::Button>(string{"Player ", 1 + index, ": ", name});
    };
    pad.up    = button("Up");
    pad.down  = button("Down");
    pad.left  = button("Left");
    pad.right = button("Right");
    pad.a     = button("A");
    pad.b     = button("B");
    pad.c     = button("C");
    pad.start = button("Start");
    if(kind == Pads::Fighting) {
      pad.x    = button("X");
      pad.y    = button("Y");
      pad.z    = button("Z");
      pad.mode = button("Mode");
    }
  }
}

//pressed buttons are low
auto TeamPlayer::Pad::nibbles(bool fighting) -> std::vector<n4> {
  auto held = [](Node::Input::Button button) -> n1 {
    platform->input(button);
    return button->value();
  };
  auto nibble = [&](Node::Input::Button bit0, Node::Input::Button bit1, Node::Input::Button bit2, Node::Input::Button bit3) -> n4 {
    n4 data;
    data.bit(0) = !held(bit0);
    data.bit(1) = !held(bit1);
    data.bit(2) = !held(bit2);
    data.bit(3) = !held(bit3);
    return data;
  };

  auto directions = nibble(up, down, left, right);
  //no pad can be pushed both ways, and some games trust that
  if(!directions.bit(0) && !directions.bit(1)) directions.bit(0,1) = 3;
  if(!directions.bit(2) && !directions.bit(3)) directions.bit(2,3) = 3;

  std::vector<n4> result{directions, nibble(b, c, a, start)};
  if(fighting) result.push_back(nibble(z, y, x, mode));
  return result;
}

auto TeamPlayer::prepare() -> void {
  const bool fighting = kind == Pads::Fighting;
  answer = {0xf, 0x0, 0x0};
  for(u32 pad : range(4)) answer.push_back(fighting ? 1 : 0);
  for(auto& pad : pads) {
    for(auto nibble : pad.nibbles(fighting)) answer.push_back(nibble);
  }
}

//TL repeats TR once the next four bits are there
auto TeamPlayer::readData() -> Data {
  n8 data;
  if(th) data = 0x3;
  else data = index < answer.size() ? answer[index] : n4(0);
  data.bit(4) = tr;
  return {data, 0x1f};
}

auto TeamPlayer::writeData(n8 data) -> void {
  n1 newTH = data.bit(6);
  n1 newTR = data.bit(5);
  if(th && !newTH) {
    prepare();
    index = newTR ? 0 : 1;
  } else if(!newTH && tr != newTR) {
    index++;
  }
  th = newTH;
  tr = newTR;
}
