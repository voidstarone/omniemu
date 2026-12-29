import Foundation

/// The Lua autoboot script that drops coins inserted at the cabinet into a
/// MAME game. MAME has no "start with N credits" option, so the script
/// pulses the machine's COIN1 input once per credit, the way a held and
/// released coin switch would, once the machine has had time to boot.
///
/// One part of `MAMESessionScript`.
enum MAMECoinScript {
    /// Emulated seconds to wait before the first coin. Arcade boards
    /// ignore the coin switch during their power-on self test, so coins
    /// dropped too early are lost.
    static let defaultBootDelay: TimeInterval = 10

    /// The script for `credits` coins. Pure, so tests can pin the output.
    ///
    /// The coin field is found by input type rather than by name, so
    /// localized or driver-specific port labels do not matter. `set_value`
    /// ORs with the real coin switch, so the physical coin button keeps
    /// working after the script finishes. The frame notifier lives in a
    /// global so Lua's collector cannot drop the subscription early.
    static func contents(credits: Int, bootDelay: TimeInterval = defaultBootDelay) -> String {
        """
        -- Written by OmniEmu: inserts the coins dropped at the cabinet.
        local credits = \(max(credits, 0))
        local boot_delay = \(String(format: "%.1f", bootDelay))
        local hold = 0.1
        local gap = 0.4
        local machine = manager.machine
        local coin_type = machine.ioport:token_to_input_type("COIN1")
        local coin
        for _, port in pairs(machine.ioport.ports) do
          for _, field in pairs(port.fields) do
            if field.type == coin_type then coin = field break end
          end
          if coin then break end
        end
        if coin and credits > 0 then
          local inserted, pressed_at, next_at = 0, nil, boot_delay
          omniemu_coin_notifier = emu.add_machine_frame_notifier(function()
            local now = machine.time:as_double()
            if pressed_at then
              if now >= pressed_at + hold then
                coin:set_value(0)
                pressed_at = nil
                inserted = inserted + 1
                next_at = now + gap
                if inserted >= credits then
                  omniemu_coin_notifier:unsubscribe()
                  omniemu_coin_notifier = nil
                end
              end
            elseif now >= next_at then
              coin:set_value(1)
              pressed_at = now
            end
          end)
        end

        """
    }
}
