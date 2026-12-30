//The Mega Drive's light guns. The console stops its picture counters, and
//raises an interrupt, when a gun sees the beam. What the games then expect to
//read comes from Eke-Eke's "Sega Genesis Lightguns" notes, how they talk to
//the guns from SGDK's joystick code.

struct LightGun : Controller {
  auto scanline(u32 line) -> maybe<n16> override;

protected:
  //where a gun points, from the top left of the picture to 65535, or below 0
  struct Aim {
    Node::Input::Axis x;
    Node::Input::Axis y;

    auto load(Node::Peripheral, string prefix = {}) -> void;
    auto poll() -> void;
  };

  //how late a gun answers, in steps of the horizontal counter and in lines
  struct Delay {
    u32 steps;
    u32 lines;
    double pace;  //how far the game thinks the beam gets for each step
  };

  virtual auto aim() -> maybe<Aim&> = 0;
  virtual auto delay() const -> Delay = 0;
};

struct Menacer : LightGun {
  Menacer(Node::Port);

  auto poll() -> void override;
  auto readData() -> Data override;
  auto writeData(n8 data) -> void override;

private:
  auto aim() -> maybe<Aim&> override;
  auto delay() const -> Delay override;

  Aim gun;
  Node::Input::Button trigger;
  Node::Input::Button b;
  Node::Input::Button c;
  Node::Input::Button start;

  n1 reset = 1;
  n4 buttons;
};

//The blue gun, with the pink one plugged into it.
struct Justifiers : LightGun {
  Justifiers(Node::Port);

  auto poll() -> void override;
  auto readData() -> Data override;
  auto writeData(n8 data) -> void override;

private:
  auto aim() -> maybe<Aim&> override;
  auto delay() const -> Delay override;

  struct Gun {
    Aim aim;
    Node::Input::Button trigger;
    Node::Input::Button start;
  } guns[2];

  n1 th = 1;
  n1 disabled = 1;
  n1 selected;
};
