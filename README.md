<div align="center">
<img src="docs/icon.png" width="128" alt="">

# ScreenOCD

**Several displays that look like one.**

English · [中文](README.zh.md)

<picture>
<source media="(prefers-color-scheme: dark)" srcset="docs/panel-dark.png">
<img src="docs/panel-light.png" width="364" alt="The panel: two displays drawn to scale with one line straight through both, sliders for brightness and volume, and the switches Level Crossing, Auto Brightness, Back in Place and Keys">
</picture>
</div>

Two displays on one desk, and the pointer comes out two centimetres lower on the other side. One is a little brighter, one a little yellower, and the same window is a quarter larger over there. ScreenOCD is a small menu bar app that puts this right, by eye, once.

## What it does

- **Level Crossing.** Bring two lines on neighbouring displays to the same height, near the top and near the bottom. From then on the pointer crosses at that height everywhere, whatever the sizes and resolutions. Where one display is taller than the other, the pointer goes to the nearest place instead of stopping at a wall. Dragged windows cross the same way.
- **Match Light.** The same grey patch on both displays. Change brightness and white with the arrow keys until they look alike.
- **Auto Brightness.** When an Apple display gets brighter or darker, the monitors go along, the way you matched them by eye.
- **Match Sound.** The same soft noise from both loudspeakers in turn, until they are equally loud.
- **Same Size.** Shows how much larger things are on one display than on the other, and which resolutions bring them closest. Nothing changes until you choose one, and it goes back by itself if you don't confirm.
- **One Wallpaper.** One picture across all displays at its true proportions, however different they are. What lies behind the frames is left out, so slanted lines run straight through. You set the gap with the arrow keys, by slanted lines and a centimetre scale on both sides of it; neither stays in the wallpaper.
- **Back in Place** (off at first). After sleep, or when a monitor is plugged in again, windows return to the display and the spot where they were, and so does a resolution that macOS changed.
- **Brightness and volume** of every display in one panel, with extra brightness on Apple displays that keep some for HDR.
- **Keys** (off at first): the keyboard's brightness and volume keys for monitors too.

Every set of displays is remembered on its own: home, office, only the laptop. The app speaks English and Chinese and follows the language of your Mac.

## What it does not do

No account, no network access, no statistics. It does not open at login unless you ask it to. Apart from brightness, white and volume, which stay as you set them, it changes these things in macOS, each only when you ask for it: lining up saves the displays in that position, as if you had dragged them there in System Settings; Same Size saves the resolution you confirmed; One Wallpaper sets the desktop picture; and Back in Place restores the resolution you had.

## Install

macOS 14 or later. Brightness, white and volume of monitors that are not from Apple need Apple silicon and a connection that passes DDC/CI on; some docks, adapters and TVs do not.

Download the zip from Releases and move ScreenOCD to Applications. It is not notarised by Apple, so macOS stops it the first time: open it once, then go to System Settings › Privacy & Security and choose **Open Anyway**.

Or build it yourself:

```sh
scripts/build-app.sh        # makes build/ScreenOCD.app
```

## Permissions

None for crossing, light, sound, sizes and wallpaper. **Keys** and **Back in Place** need one, Accessibility, because macOS lets no app see key presses or move windows of others without it: click *Allow in System Settings…* in the panel. On macOS 27.3 and later, click **+** there, choose ScreenOCD, then **Override System Protections**; with *Choose Apps* the keys do not work and only windows of the chosen apps go back. With Keys on, macOS shows it every key press; it acts on the brightness, volume and mute keys, lets all others through and keeps nothing. Back in Place remembers only where windows are, not their titles or contents, and forgets it when you quit. After an update macOS may want the permission given again: remove ScreenOCD from the list and add it anew.

## Good to know

- While it runs, System Settings shows your displays touching only at a corner. That is on purpose: otherwise macOS would draw part of the pointer on the other display at its own height. It goes back when you quit.
- If you also use [Crisp](https://github.com/didriksg/Crisp), turn off one of the two: its switch for crossing uneven edges, or Level Crossing here.
- Moved a display to the other side of the desk? Turn Level Crossing off, drag it there in System Settings › Displays, then line up again.
- Back in Place moves windows on the desktop you see. Those on other desktops follow when you go there; minimised and full-screen windows are left alone.
- One Wallpaper sets the desktop you see. *Undo* brings back the earlier wallpaper, moving ones included. If you have chosen another one in the meantime, only the displays that still need it are changed.
- Screenshots are not affected by the extra brightness.
- Developed on macOS 27 with two displays. Three or more are covered by tests, but have not been tried on a real desk yet. Reports are welcome.

## How it works

Two matched lines give a straight-line mapping between the edges of two displays, so no millimetres are needed; the sizes that displays report are often wrong. The core (`Sources/ScreenOCDCore`) has no dependency on AppKit and is tested: `swift test`. `scripts/pictures.sh en docs` draws the panel with invented displays.

## Thanks

- [Crisp](https://github.com/didriksg/Crisp) (MIT): the look of the panel, the keys, how far a key press goes, extra brightness
- [Strait](https://github.com/seiry/strait) (MIT): crossing by real height
- [MonitorControl](https://github.com/MonitorControl/MonitorControl) and [m1ddc](https://github.com/waydabber/m1ddc) (MIT): talking to monitors
- [BrightIntosh](https://github.com/niklasr22/BrightIntosh), which showed that extra brightness works at all, and [LittleBigMouse](https://github.com/mgth/LittleBigMouse), which does crossing on Windows (no code from either)

## The name

It is about us and our screens, not about the illness. Obsessive-compulsive disorder is far more than liking straight lines; the [International OCD Foundation](https://iocdf.org) has information and help.

## Support

ScreenOCD is free, with nothing locked. If it made your desk easier to look at, you can [buy me a coffee](https://github.com/sponsors/hanknano).

## Licence

[MIT](LICENSE), [third-party notices](THIRD_PARTY_NOTICES.md)
