<div align="center">

<img src="docs/images/icoon.png" width="128" alt="Velieko icon">

# Velieko <sup>beta</sup>

**Bring your desktop to life.** Live wallpapers for your Mac: your own videos and photos, or calm, moving landscapes.

**English** · [Nederlands](README.nl.md)

### [⬇︎ Download Velieko](https://github.com/catelixs/Velieko/releases/latest/download/Velieko.dmg)

**Velieko is in beta.** We are still working hard on it, so some things may change or not work perfectly yet. Something wrong? [Let us know](https://github.com/catelixs/Velieko/issues).

macOS 13 or newer · Apple Silicon and Intel · free

<img src="docs/images/venster.png" width="640" alt="The Velieko window">

</div>

## Install

1. Download and open **Velieko.dmg**.
2. Drag **Velieko** to **Applications**.
3. Open Velieko. macOS says it *could not verify* that Velieko is free of malware. Click **Done** (not *Move to Trash*).
4. Go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway** next to Velieko. Confirm with your password or Touch ID.

You only do this once. Updates from inside the app don't show the warning again.

**Why the warning?** Apple only trusts apps from developers who pay for a developer account and send every version to Apple to be checked. Velieko is a free hobby project without that account. The warning does not mean something is wrong: all the source code is here, so anyone can check it or build the app themselves.

**Prefer Terminal?** After step 2 this does the same as step 3 and 4:

```bash
xattr -dr com.apple.quarantine /Applications/Velieko.app
```

## What can it do?

- **See it first, then save**: choose the place (desktop, lock screen or screen saver), click a wallpaper and click **Save**. Nothing changes before that.
- **Your own videos** as wallpaper: drag them into the window and set the volume, speed, start and end for each video. Remove one with the bin on its picture.
- **GIFs**: a moving GIF becomes a smooth looping video. One that does not fit your screen is shown whole, on a blurred copy of itself.
- **Your own photos** with snow, rain, light rays, floating dust, mist or twinkling stars.
- **A clock on your desktop**: digital, with hands or in words, in any font on your Mac (search it by name). Drag the clock and the date to where you want them, or set their exact place with sliders and numbers, and choose the size, thickness, colours, outline, glow and more, or let Velieko surprise you. The weather and your battery can stand next to the date. The digits can stand *behind* the mountains, trees or city in a video with a still camera and a clear sky, and in photos also behind one clear person, animal or thing (macOS 14 or newer). The date, weather and battery can go behind it as well. Not quite right? Click **Adjust…** and paint yourself what stands in front.
- **Find match** (experiment): Velieko looks at the light, colours and calm places of your whole wallpaper, suggests clocks that suit it, and first checks that each one can be read. This happens on your Mac, nothing is sent anywhere.
- **3D**: the clock and the wallpaper, or the figure and the background of a photo, move apart along with your mouse.
- **Sixteen live templates**, free to use: Forest Road, Mountain Day, Desert Dunes, Calm Sea and Colour Waves (these four follow your clock, from sunrise to starry night), Aurora, Blue Planet, Sunrise Lake, Waterfall, Grand Canyon, Mountain Cloud, Misty River, Thunderstorm, Lava Lake, The Sun and Black Hole.
- **Playlist for the desktop**: turn on **Switch automatically** and tick the videos and photos that take turns. Choose **By time of day** for a lighter wallpaper in the morning and afternoon and a darker one in the evening and at night, or set yourself under **When** which one comes when. Or choose **At set times** and pick under **From** the time each one comes, such as 14:00 and 20:30. With more screens, tick **Every screen** and each screen shows another one.
- **Desktop, lock screen and screen saver**: each shows one wallpaper, the same or a different one. The picture in each button shows what is there now (the moving lock screen is experimental; if it stays still, the panel tells you why and how to fix it). macOS itself turns the display off a few seconds after you lock your Mac; press a key and your wallpaper plays on.
- **Clock behind your landscape**: the numbers (and if you like the date and the weather too) stand behind the mountains, trees or city. Not quite right? Click **Customise…** and paint yourself what stands in front.
- **Several screens**, each with its own wallpaper.
- **Quality or battery**: choose Battery, Balanced or Quality, or set the sharpness and frames per second yourself. When your Mac gets hot, Velieko plays lighter by itself.
- **Your rules**: mute or pause when you use another app, another app plays sound, an app fills the screen, you are on battery or in Low Power Mode, the screen is locked or you are away. You can also set a rule for one particular app, such as a game.
- **Share** with a code, link or file.
- **Lives in the menu bar**, not in the Dock.
- **Updates with one click**, from the menu bar.
- **A look of your own**: nine themes, your own colours (or those of your wallpaper), round or straight corners, letters and effects. Or click **Surprise me**.
- **English and Dutch**, to choose under Settings.

<img src="docs/images/sjablonen.jpg" alt="The templates">

## More apps

Velieko is part of a family of small, free apps for your Mac. They share one style and work together.

**Try [Nuviko](https://github.com/catelixs/Nuviko)** (beta): it installs and updates all of them with one click, and after Nuviko itself you don't see the macOS warning again.

| App | What it does |
|---|---|
| [**Curviko**](https://github.com/catelixs/Curviko) | Make your cursor your own: custom cursors, trails, click effects and a little buddy. |
| [**Widiko**](https://github.com/catelixs/Widiko) | Widgets you design yourself: clocks, weather, calendar, photos and more. |
| **Ikooniko** | Coming soon: make your icons your own: other icons, folder colours and packs for your whole Mac. |
| **Dockiko** | Coming soon: make your Dock your own. |

## Privacy

No account, no ads, no tracking. Your videos and photos stay on your Mac; the place where a photo was taken is left out of the copy Velieko keeps. Once a day Velieko checks GitHub for a new version; you can turn that off. It only installs one when you click **Update now**. If you turn on the weather, Velieko asks [Open-Meteo](https://open-meteo.com) for the weather in the town you typed in; nothing else is sent along. Otherwise the app only goes online when you open a shared link.

## Remove

In Velieko, choose **Lock screen**, turn off the switch and click **Save**; do the same for **Screen saver**. Then turn off **Open when I log in** under **Settings**. Your own background and screen saver come back. Quit the app and drag it to the Trash. Your videos and photos are in `~/Library/Videos/Velieko`, the settings in `~/Library/Application Support/Velieko`.

## Build it yourself

You don't need Xcode, only the Command Line Tools (`xcode-select --install`):

```bash
git clone https://github.com/catelixs/Velieko.git
cd Velieko
./Scripts/build-app.sh
open Velieko.app
```

More technical details (in Dutch) are in [docs/ONTWIKKELING.md](docs/ONTWIKKELING.md).

## Support

Velieko is free and stays free. If you like it, you can [buy us a coffee on Ko-fi](https://ko-fi.com/catelixs).

## Licence

The code is available under the [MIT licence](LICENSE): use, change and share it as you like, as long as you include the licence text.

The wallpapers that come with Velieko are not covered by that licence:

| Template | Maker | Licence |
| --- | --- | --- |
| Forest Road | John Towner | [Unsplash licence](https://unsplash.com/license) |
| Aurora, Blue Planet | [NASA, Expedition 67-68](https://images.nasa.gov/details/jsc2023m000111_Earth_in_4K_Space_Station_Expedition_67_68_Edition) | [NASA media, not copyrighted](https://www.nasa.gov/nasa-brand-center/images-and-media/) |
| Sunrise Lake | [Glacier National Park (NPS)](https://commons.wikimedia.org/wiki/File:Sunrise_at_Swiftcurrent_Lake_%2826145798446%29.webm) | Public domain |
| Waterfall | [Leonhard Lenz](https://commons.wikimedia.org/wiki/File:Geroldsauer_Wasserfall_2020-03-13.webm) | CC0 |
| Grand Canyon | [Grand Canyon National Park (NPS)](https://commons.wikimedia.org/wiki/File:B-roll_Video_-_Time-lapse_of_Clouds_over_the_Canyon_-_November_20,_2025_%2855087231001%29.webm) | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) (also marked as public domain, as a work of the US government) |
| Mountain Cloud | [Stepleton](https://commons.wikimedia.org/wiki/File:Lenticular_cloud_over_Longs_Peak,_Colorado_(time_lapse).ogv) | CC0 |
| Misty River | [Digitura](https://commons.wikimedia.org/wiki/File:Misty_river.webm) | CC0 |
| Thunderstorm | [NathanScientific](https://commons.wikimedia.org/wiki/File:Lightning_storm_over_Colorado,_USA.ogg) | CC0 |
| Lava Lake | [Hawaiʻi Volcanoes National Park (NPS), J. Wei](https://commons.wikimedia.org/wiki/File:HAVO_20230607_timeplapse_LAVA_LAKE_VIDEO_J_Wei_(52958939258).webm) | Public domain |
| The Sun | [NASA's Scientific Visualization Studio/SDO](https://science.nasa.gov/svs/sdo-video-toolkit/) | [NASA media, not copyrighted](https://science.nasa.gov/svs/svs-faq) |
| Black Hole | [NASA's Goddard Space Flight Center/Jeremy Schnittman](https://science.nasa.gov/svs/black-hole-accretion-disk-visualization) | [NASA media, not copyrighted](https://science.nasa.gov/svs/svs-faq) |

Mountain Day, Desert Dunes, Calm Sea and Colour Waves are drawn by Velieko itself and are part of the code.

The weather comes from [Open-Meteo.com](https://open-meteo.com/) ([CC BY 4.0](https://open-meteo.com/en/licence)), and towns are found with place names from [GeoNames](https://www.geonames.org/) ([CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)).

The videos were cropped, made lighter and turned into seamless loops. NASA and the National Park Service have nothing to do with Velieko and do not endorse it.
