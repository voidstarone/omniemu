#pragma once

//A disc like vfs::cdrom, whose layout code this is, that is read as it plays
//instead of being held in memory. A thread of its own reads ahead, as the disc
//may be on a slow drive, and as the readers run on stacks too small for it.

#include <condition_variable>
#include <list>
#include <mutex>
#include <thread>

#include <nall/vfs/cdrom.hpp>

namespace nall::vfs {

struct streamed_cdrom : file {
  static auto open(const string& location) -> std::shared_ptr<streamed_cdrom> {
    struct enable_make_shared : streamed_cdrom { using streamed_cdrom::streamed_cdrom; };
    auto instance = std::make_shared<enable_make_shared>();
    const bool loaded = location.iendsWith(".chd") ? instance->loadCHD(location) : instance->loadCUE(location);
    if(!loaded) return {};
    instance->_reader = std::thread([self = instance.get()] { self->readAhead(); });
    return instance;
  }

  ~streamed_cdrom() {
    if(!_reader.joinable()) return;
    {
      std::lock_guard lock(_mutex);
      _stop = true;
    }
    _wanted.notify_one();
    _reader.join();
  }

  //the disc is never in one piece
  auto data() const -> const u8* override { return nullptr; }
  auto data() -> u8* override { return nullptr; }
  auto size() const -> u64 override { return _subchannel.size() / 96 * SectorSize; }
  auto offset() const -> u64 override { return _offset; }
  auto resize(u64 size) -> bool override { return false; }

  auto seek(s64 offset, index mode) -> void override {
    if(mode == index::absolute) _offset  = (u64)offset;
    if(mode == index::relative) _offset += (s64)offset;
  }

  auto read() -> u8 override {
    if(_offset >= size()) return 0x00;
    const u32 sector = _offset / SectorSize;
    const u32 byte = _offset % SectorSize;
    _offset++;
    if(byte >= UserSize) return _subchannel[sector * 96ull + byte - UserSize];
    if(sector / BlockSectors != _number || !_current) {
      _number = sector / BlockSectors;
      _current = fetch(_number);
    }
    return (*_current)[sector % BlockSectors * UserSize + byte];
  }

  auto write(u8 data) -> void override {}

private:
  static constexpr u32 UserSize = 2352;
  static constexpr u32 SectorSize = UserSize + 96;
  static constexpr u32 BlockSectors = 32;
  static constexpr u32 BlocksAhead = 8;   //over three seconds
  static constexpr u32 BlocksKept = 64;   //about five megabytes
  using Block = std::vector<u8>;

  struct Extent {
    s32 lba;
    u32 sectors;
    u32 length;                                        //of each sector in the file
    std::function<bool (u32 sector, u8* target)> read;  //counted from the first one
  };

  static auto positionOf(s32 lba) -> u32 {
    return CD::LeadInSectors + CD::LBAtoABA(lba);
  }

  //called by the console

  auto fetch(u32 number) -> std::shared_ptr<const Block> {
    std::unique_lock lock(_mutex);
    _next = number;
    _wanted.notify_one();
    _arrived.wait(lock, [&] { return find(number) != nullptr; });
    return find(number);
  }

  //called with the lock

  auto find(u32 number) const -> std::shared_ptr<const Block> {
    for(auto& [n, block] : _blocks) if(n == number) return block;
    return {};
  }

  auto nextMissing() const -> maybe<u32> {
    const u32 count = (_subchannel.size() / 96 + BlockSectors - 1) / BlockSectors;
    for(u32 number = _next; number < min(count, _next + 1 + BlocksAhead); number++) {
      if(!find(number)) return number;
    }
    return nothing;
  }

  //the thread

  auto readAhead() -> void {
    std::unique_lock lock(_mutex);
    while(true) {
      maybe<u32> number;
      _wanted.wait(lock, [&] { return _stop || (number = nextMissing()); });
      if(_stop) return;
      lock.unlock();
      auto block = load(*number);
      lock.lock();
      _blocks.push_back({*number, std::move(block)});
      if(_blocks.size() > BlocksKept) _blocks.pop_front();
      _arrived.notify_one();
    }
  }

  auto load(u32 number) const -> std::shared_ptr<const Block> {
    auto block = std::make_shared<Block>(BlockSectors * UserSize);
    for(u32 n : range(BlockSectors)) loadSector(number * BlockSectors + n, block->data() + n * UserSize);
    return block;
  }

  auto loadSector(u32 position, u8* target) const -> void {
    for(auto& extent : _extents) {
      const u32 first = positionOf(extent.lba);
      if(position < first || position >= first + extent.sectors) continue;
      if(extent.length == 2048) {
        //ISO: generate header + parity data
        if(!extent.read(position - first, target + 16)) return;
        nall::memory::assign(target + 0,  0x00, 0xff, 0xff, 0xff, 0xff, 0xff);  //sync
        nall::memory::assign(target + 6,  0xff, 0xff, 0xff, 0xff, 0xff, 0x00);  //sync
        auto msf = CD::MSF::fromABA(position - CD::LeadInSectors);
        target[12] = BCD::encode(msf.minute);
        target[13] = BCD::encode(msf.second);
        target[14] = BCD::encode(msf.frame);
        target[15] = 0x01;  //mode
        CD::RSPC::encodeMode1({target, UserSize});
      } else {
        extent.read(position - first, target);
      }
      return;
    }
  }

  //the layout

  auto loadCUE(const string& location) -> bool {
    Decode::CUE cuesheet;
    if(!cuesheet.load(location, nullptr, nullptr)) return false;

    CD::Session session;
    s32 lbaFileBase = 0;
    s32 lbaIndex = 0;
    for(auto& file : cuesheet.files) {
      auto handle = std::make_shared<file_buffer>(nall::file::open({Location::path(location), file.name}, nall::file::mode::read));
      if(!*handle) return false;
      u64 position = 0;
      if(file.type == "wave") {
        Decode::WAV wave;
        if(!wave.open({Location::path(location), file.name})) return false;
        position = wave.headerSize;
      }
      for(auto& track : file.tracks) {
        auto& entry = session.tracks[track.number];
        entry.control = track.type == "audio" ? 0b0000 : 0b0100;
        if(track.pregap) lbaFileBase += track.pregap();
        for(auto& index : track.indices) {
          auto& place = entry.indices[index.number];
          if(index.lba >= 0) {
            place.lba = lbaFileBase + index.lba;
            place.end = lbaFileBase + index.end;
            const u32 length = track.sectorSize();
            _extents.push_back({place.lba, index.sectorCount(), length, [=](u32 sector, u8* target) {
              handle->seek(position + (u64)sector * length);
              handle->read({target, length});
              return true;
            }});
            position += (u64)index.sectorCount() * length;
            if(index.number == 0 && track.pregap) {
              place.lba -= track.pregap();
              place.end -= track.pregap();
            }
          } else {
            //insert gap
            place.lba = lbaIndex;
            place.end = lbaIndex + (index.number == 0 ? track.pregap() : track.postgap()) - 1;
          }
          lbaIndex = place.end + 1;
        }
        if(track.postgap) lbaFileBase += track.postgap();
      }
      lbaFileBase = lbaIndex;
    }
    return finish(session, lbaFileBase);
  }

  auto loadCHD(const string& location) -> bool {
    auto chd = std::make_shared<Decode::CHD>();
    if(!chd->load(location)) return false;

    CD::Session session;
    s32 lbaIndex = 0;
    for(auto& track : chd->tracks) {
      auto& entry = session.tracks[track.number];
      entry.control = track.type == "AUDIO" ? 0b0000 : 0b0100;
      for(auto& index : track.indices) {
        entry.indices[index.number].lba = index.lba;
        entry.indices[index.number].end = index.end;
        lbaIndex = index.end + 1;
        if(index.chd_lba < 0) continue;  //a gap that is not in the file
        _extents.push_back({index.lba, index.sectorCount(), track.type == "MODE1" ? 2048u : UserSize,
          [chd, first = index.lba](u32 sector, u8* target) {
            auto data = chd->read(first + sector);
            nall::memory::copy(target, data.data(), data.size());
            return !data.empty();
          }
        });
      }
    }
    return finish(session, lbaIndex);
  }

  auto finish(CD::Session& session, s32 end) -> bool {
    session.leadIn.lba = -(CD::LeadInSectors + CD::Track1Pregap);
    session.leadIn.end = -CD::Track1Pregap - 1;
    session.leadOut.lba = end;
    session.leadOut.end = end + CD::LeadOutSectors - 1;

    session.firstTrack = 0xff;
    for(u32 number : range(100)) {
      auto& track = session.tracks[number];
      if(!track) continue;
      if(session.firstTrack > 99) session.firstTrack = number;
      for(u32 index : range(100)) {
        if(track.indices[index]) { track.firstIndex = index; break; }
      }
      for(u32 index : reverse(range(100))) {
        if(track.indices[index]) { track.lastIndex = index; break; }
      }
      session.lastTrack = number;
    }
    if(session.firstTrack > 99) return false;

    const u32 sectors = positionOf(end) + CD::LeadOutSectors;
    _subchannel = session.encode(sectors);
    _subchannel.resize(sectors * 96ull);
    return true;
  }

  std::vector<u8> _subchannel;
  std::vector<Extent> _extents;

  u64 _offset = 0;
  u32 _number = 0;
  std::shared_ptr<const Block> _current;

  std::thread _reader;
  std::mutex _mutex;
  std::condition_variable _wanted;
  std::condition_variable _arrived;
  std::list<std::pair<u32, std::shared_ptr<const Block>>> _blocks;
  u32 _next = 0;
  bool _stop = false;
};

}
