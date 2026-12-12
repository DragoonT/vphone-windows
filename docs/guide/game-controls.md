---
title: Game controls
---

Game controls map physical keyboard keys and one SDL-recognised controller to
held touches on the phone picture. They are intended for games with on-screen
buttons, sticks or camera areas. The app ships examples, not game-specific presets.

**What was tried** (2026-12-07, one machine): rotation both ways with clicks in landscape, pinch zoom
and a WASD stick in Maps, a key bound to a button in osu!, Reload, Edit and the coordinate display.
**Not verified:** a real controller, a touch screen on the PC, and any game other than
[osu!](../compatibility.md#osu-in-play).

## Select and edit a profile

Open **Phone > Game controls**. The list refreshes in the background each time
the submenu opens. It lists `.txt` files from `controls` in the phone folder,
then `controls` beside the installed launcher. A check marks the active profile.
Nothing is loaded automatically at startup.

- **Off** releases mapped contacts and disables mapping. The status says **Controls: Off**.
- Select a profile to load it. Success says **Controls: NAME (N bindings)**.
- **Edit...** opens the active profile in Notepad. A shipped example is copied
  into the phone folder before editing; an existing phone copy is preserved.
  With no active profile, it opens the pending edit or creates
  `controls\My controls.txt` in the phone folder from a commented template.
- Save in Notepad, then use **Reload** (**Ctrl+G**) to load the edited file,
  including a new file or the phone-folder copy of an example. Otherwise Reload
  reloads the active profile; with Off and no pending edit it keeps controls off.
  Selecting Off clears the pending edit. The file path appears as a menu tooltip
  when two profiles have the same name.

The supplied **Thumb stick and buttons.txt** example uses WASD, Space, J, K and L,
plus a controller stick and buttons. **Drive.txt** uses Left/Right and the
controller D-pad. Adjust their positions for your game. They are unverified examples.

Toggle **Phone > Game controls > Show mouse position**, then move over the
picture. The status bar shows percentages such as **x 85.0  y 80.2**, sampled by
a 100 ms timer while enabled. Bars and window chrome are excluded. Turn it off
to read action results without the coordinates replacing them.

## Rotation and pinch

**View > Rotate left** (**Ctrl+Left**) and **Rotate right** (**Ctrl+Right**) turn
the picture by a quarter turn. The shell changes shape and keeps the picture's
scale if it fits, otherwise it fits the screen's working area. Since 0.5.28 iOS
is also told that the device was turned, so an iPad's Home Screen and apps that
support it go to landscape, as on a real device. An app that keeps one
orientation stays as it is. On an iPhone Duo only the picture is turned. Before
0.5.28 only the picture and its input coordinates were turned on every device.

Hold Ctrl before pressing the left mouse button, then drag to pinch. A second
finger mirrors the pointer about the picture's centre. Release the mouse button
to lift both; releasing Ctrl alone does not end the pinch. The usual focusing
click is suppressed, so focus the picture before starting the gesture.

## Profile format

Save UTF-8 text, with or without a BOM. Lines may use Windows or Unix line endings.
Whitespace separates tokens. Blank lines are ignored; `#` begins a comment
anywhere on a line. Names are lowercase and case-sensitive. There is no quoting
or escaping inside a profile.

```text
# Coordinates are percentages of the picture as shown, after rotation.
stick w a s d 18 75 10
tap space 85 80
tap pad:a 85 80
stick pad:left 18 75 10
drag pad:right 60 50 25
```

This example contains more bindings than can hold fingers at once. Only three
mapped contacts can be active simultaneously, in addition to the mouse.

| Binding | Meaning |
|---|---|
| `tap <key-or-pad-button> <x> <y>` | Hold a touch until the control is released |
| `stick <up-key> <left-key> <down-key> <right-key> <x> <y> <radius>` | Four keyboard keys move a virtual stick |
| `stick pad:left <x> <y> <radius>` | Left analog stick moves a virtual stick; `pad:right` also works |
| `drag pad:right <x> <y> <radius>` | Right analog stick drags a camera area; `pad:left` also works |

Numbers must be finite and within 0 through 100 inclusive; radius must be greater
than zero. Decimal and exponent notation are accepted. X increases rightwards,
y downwards. Radius is a percentage of shown width on both axes, with height
conversion preserving a circular stick. Positions outside the picture clamp
to its edge. Rotate first, then measure the coordinates for that orientation.

Keyboard controls name physical USB positions, independent of keyboard layout:
`a` through `z`, `0` through `9`, `f1` through `f12`, `enter`, `escape`,
`backspace`, `tab`, `space`, `minus`, `equals`, `leftbracket`, `rightbracket`,
`backslash`, `semicolon`, `apostrophe`, `grave`, `comma`, `period`, `slash`,
`left`, `right`, `up`, `down`, `lctrl`, `rctrl`, `lshift`, `rshift`, `lalt`, `ralt`.
Mapped keys are consumed on press and release, including when no touch slot is
free. Unmapped keys keep their normal guest route. Key repeats are ignored.

Controller buttons are `pad:a`, `pad:b`, `pad:x`, `pad:y`, `pad:back`, `pad:guide`,
`pad:start`, `pad:leftstick`, `pad:rightstick`, `pad:leftshoulder`,
`pad:rightshoulder`, `pad:up`, `pad:down`, `pad:left`, `pad:right`.
The letter buttons mean SDL's south/east/west/north positions. Triggers are not
supported profile controls. Devices are whatever SDL recognises as a gamepad;
only the first available controller is used. Hardware recognition, hot-plug and
controller variants remain unverified here.

A key, button or analog stick can occur in only one binding, including inside
a four-key stick. Four-key sticks accept keyboard keys only. An empty profile
is valid and enables mapping with zero bindings.

Keyboard stick diagonals are normalised; opposite directions cancel. Neutral
lifts the finger. Analog sticks use a radial 0.2 dead zone and rescale the
remaining range. A camera drag moves at up to one radius per second, lifting
and restarting at its centre at the travel limit or picture edge; neutral lifts
it. These are implementation settings, not measured latency or speed guarantees.

## Limits and troubleshooting

There are three shared slots for mapped fingers and the pinch's second finger,
plus the mouse slot. Held contacts keep their slots. When slots are full, other
mappings wait; bindings considered together use profile order. Release another
control to make room. Real touch also shares the four total slots and remains
unverified with host touch hardware.

Focus loss, hiding/minimising, rotation and profile replacement release contacts.
Keyboard controls need a fresh physical press after cleanup. Held controller
controls can resume when focus and visibility return. Profile changes also
release guest keys and mouse buttons.

If loading fails, the status bar shows the window's **error ...** reply, including
the profile line for parse errors. The previous profile stays active. Check the
spelling, duplicate controls, numeric ranges and UTF-8 encoding, then save and
reload. An unavailable or removed file also leaves the previous profile active.

Before the picture exists, requests say **Phone picture is still starting**.
If **Window controls are not connected** appears, the shell will quietly retry
the local window connection. After reconnecting it reapplies the last rotation
and active profile. A matching rebuilt emulator and graphics library are required;
an older build does not supply this Windows control protocol. A local port chosen
at startup can also be taken by another process before the window binds it.

If touches land in the wrong place, check rotation and use **Show mouse position**
over the visible game controls. If controller input does nothing, confirm the
profile contains controller bindings and focus the picture. No tested controller
list or game compatibility claim is available yet. See [Compatibility](../compatibility.md)
for the separately recorded app tests.
