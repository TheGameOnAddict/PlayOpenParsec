import Foundation

struct Event: Equatable { let key: UInt32; let pressed: Bool }
var events: [Event] = []
let input = KeypadInput { events.append(Event(key: $0, pressed: $1)) }
func expect(_ expected: [Event], _ message: String) {
    precondition(events == expected, "\(message): \(events)")
    events.removeAll()
}
func e(_ key: UInt32, _ down: Bool) -> Event { Event(key: key, pressed: down) }

let hold = KeypadButton(label: "W", keys: [26])
input.down(hold); input.down(hold); input.up(hold)
expect([e(26, true), e(26, false)], "hold and duplicate touch")
let tap = KeypadButton(label: "Alt Tab", keys: [43, 226, 43], mode: .tap)
input.down(tap); input.up(tap)
expect([e(226, true), e(43, true), e(43, false), e(226, false)], "tap chord order and deduplication")
let toggle = KeypadButton(label: "Shift", keys: [225], mode: .toggle)
input.down(toggle); input.up(toggle)
expect([e(225, true)], "toggle remains down")
input.down(toggle); input.up(toggle)
expect([e(225, false)], "toggle releases on second tap")
let first = KeypadButton(label: "Ctrl A", keys: [224, 4])
let second = KeypadButton(label: "Ctrl C", keys: [224, 6])
input.down(first); input.down(second); input.up(first); input.up(second)
expect([e(224, true), e(4, true), e(6, true), e(4, false), e(6, false), e(224, false)], "shared modifier ownership")
input.down(toggle); input.releaseAll(); input.releaseAll()
expect([e(225, true), e(225, false)], "cleanup is idempotent")
input.down(hold); input.release(hold.id); input.up(hold)
expect([e(26, true), e(26, false)], "cancel then touch up")
input.down(toggle); input.releaseAll(); input.down(toggle)
expect([e(225, true), e(225, false), e(225, true)], "toggle can restart after cleanup")
input.releaseAll()
let original = KeypadButton(label: "Alt Tab", keys: [226, 43], mode: .tap, x: 0.2, y: 0.8)
let decoded = try JSONDecoder().decode(KeypadButton.self, from: JSONEncoder().encode(original))
precondition(decoded.id == original.id && decoded.keys == original.keys && decoded.mode == .tap && decoded.x == 0.2 && decoded.y == 0.8)
precondition(KeypadKeys.select(4, in: [44], combo: false) == [4], "Single key replaces Space")
precondition(KeypadKeys.select(43, in: [226], combo: true) == [226, 43], "Combo adds keys")
precondition(KeypadKeys.select(226, in: [226, 43], combo: true) == [43], "Combo removes keys")
precondition(KeypadKeys.select(4, in: [], combo: false) == [4], "New button selects first key")
precondition(Set(KeypadKeys.all.map { $0.code }).count == KeypadKeys.all.count, "Unique key identifiers")
print("Keypad input, key selection and persistence tests passed")

precondition(KeypadKeys.pad.count == 17)
precondition(Set(KeypadKeys.pad.map { $0.code }).isDisjoint(with: KeypadKeys.all.map { $0.code }))
for entry in KeypadKeys.pad {
    events.removeAll()
    let control = KeypadButton(label: entry.name, keys: [entry.code], mode: .tap)
    input.down(control)
    expect([e(entry.code, true), e(entry.code, false)], "gamepad press and release")
}

precondition(StickVector.from(x: 0.02, y: -0.03) == .center)
precondition(StickVector.from(x: 2, y: 0).axisX == 32767)
precondition(StickVector.from(x: 0, y: -1).axisY == -32767)
let diagonal = StickVector.from(x: 1, y: 1)
precondition(diagonal.axisX == diagonal.axisY && diagonal.axisX == 23170)
let analog = KeypadButton(label: "Move", keys: [], joystick: .left)
let savedStick = try JSONDecoder().decode(KeypadButton.self, from: JSONEncoder().encode(analog))
precondition(savedStick.joystick == .left && decoded.joystick == nil)

precondition(RemoteText.strokes("A!\r\n\tz")?.map { $0.key } == [4,30,40,43,29])
precondition(RemoteText.strokes("A!z")?.map { $0.shift } == [true,true,false])
precondition(RemoteText.strokes("abc🌍") == nil)
for code in 32...126 { precondition(RemoteText.strokes(String(UnicodeScalar(code)!))?.count == 1) }
