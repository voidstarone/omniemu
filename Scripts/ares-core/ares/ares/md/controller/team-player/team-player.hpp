//Sega's multitap for four pads, which it reads out one after the other.

struct TeamPlayer : Controller {
  enum class Pads : u32 { Control, Fighting };

  TeamPlayer(Node::Port, Pads);

  auto readData() -> Data override;
  auto writeData(n8 data) -> void override;

private:
  auto prepare() -> void;

  struct Pad {
    Node::Input::Button up;
    Node::Input::Button down;
    Node::Input::Button left;
    Node::Input::Button right;
    Node::Input::Button a;
    Node::Input::Button b;
    Node::Input::Button c;
    Node::Input::Button x;
    Node::Input::Button y;
    Node::Input::Button z;
    Node::Input::Button mode;
    Node::Input::Button start;

    auto nibbles(bool fighting) -> std::vector<n4>;
  } pads[4];

  const Pads kind;
  std::vector<n4> answer;
  u32 index = 0;
  n1 th = 1;
  n1 tr = 1;
};
