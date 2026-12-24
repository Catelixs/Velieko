<div align="center">

<img src="docs/images/icoon.png" width="128" alt="Velieko-icoon">

# Velieko <sup>beta</sup>

**Laat je bureaublad bewegen.** Live wallpapers voor je Mac: eigen video's en foto's, of rustige, bewegende landschappen.

[English](README.md) · **Nederlands**

### [⬇︎ Download Velieko](https://github.com/catelixs/Velieko/releases/latest/download/Velieko.dmg)

**Velieko is nog in bèta.** We werken er nog hard aan, dus sommige dingen kunnen nog veranderen of werken nog niet perfect. Gaat er iets mis? [Laat het ons weten](https://github.com/catelixs/Velieko/issues).

macOS 13 of nieuwer · Apple Silicon en Intel · gratis

<img src="docs/images/venster-nl.png" width="640" alt="Het venster van Velieko">

</div>

## Installeren

1. Download en open **Velieko.dmg**.
2. Sleep **Velieko** naar **Applications** (dat is je map Programma's).
3. Open Velieko. macOS zegt dat het *niet kon verifiëren* dat Velieko vrij is van malware. Klik op **Gereed** (niet op *Verplaats naar prullenmand*).
4. Ga naar **Systeeminstellingen → Privacy en beveiliging**, scrol naar beneden en klik bij Velieko op **Open toch**. Bevestig met je wachtwoord of Touch ID.

Dit doe je maar één keer. Updates vanuit de app geven de waarschuwing niet opnieuw.

**Waarom die waarschuwing?** Apple vertrouwt alleen apps van ontwikkelaars die betalen voor een ontwikkelaarsaccount en elke versie naar Apple sturen om te laten controleren. Velieko is een gratis hobbyproject zonder dat account. De waarschuwing betekent niet dat er iets mis is: alle broncode staat hier, dus iedereen kan hem nakijken of de app zelf bouwen.

**Liever Terminal?** Na stap 2 doet dit hetzelfde als stap 3 en 4:

```bash
xattr -dr com.apple.quarantine /Applications/Velieko.app
```

## Wat kan het?

- **Eerst zien, dan bewaren**: kies de plek (bureaublad, lockscreen of screensaver), klik op een wallpaper en klik op **Bewaar**. Daarvoor verandert er niets.
- **Eigen video's** als wallpaper: sleep ze in het venster en stel per video het volume, de snelheid, het begin en het einde in. Weghalen doe je met het prullenbakje op het plaatje.
- **GIF's**: een bewegende GIF wordt een vloeiende video die rondgaat. Past hij niet bij je scherm, dan zie je hem heel, op een vervaagde kopie van zichzelf.
- **Eigen foto's** met sneeuw, regen, lichtstralen, zwevend stof, mist of fonkelende sterren.
- **Zestien live sjablonen**, vrij te gebruiken: Bosweg, Bergdag, Woestijnduinen, Kalme zee en Kleurgolven (deze vier volgen je klok, van zonsopkomst tot sterrennacht), Poollicht, Blauwe planeet, Bergmeer, Waterval, Grand Canyon, Bergwolk, Mistige rivier, Onweer, Lavameer, De zon en Zwart gat.
- **Afspeellijst voor het bureaublad**: zet **Wissel automatisch** aan en vink aan welke video's en foto's elkaar afwisselen. Kies **Per dagdeel** voor een lichtere wallpaper 's ochtends en 's middags en een donkerdere 's avonds en 's nachts, of kies zelf bij **Wanneer** welke wanneer komt. Of kies **Op vaste tijden** en kies bij **Vanaf** hoe laat elke komt, bijvoorbeeld 14:00 en 20:30. Met meer schermen vink je **Elk scherm** aan, dan toont elk scherm een andere.
- **Bureaublad, lockscreen en screensaver**: elk toont één wallpaper, dezelfde of een andere. Het plaatje in elke knop laat zien wat daar nu staat (bewegend lockscreen is experimenteel; blijft het stilstaan, dan zegt het paneel waarom en wat je kunt doen). macOS zet zelf het scherm uit, een paar seconden nadat je je Mac vergrendelt; druk op een toets en je wallpaper speelt verder.
- **Klok in elk lettertype van je Mac**: zoek het lettertype gewoon op naam.
- **Klok achter je landschap**: de cijfers (en als je wilt ook de datum en het weer) staan achter de bergen, bomen of stad. Klopt het niet helemaal, klik dan op **Aanpassen…** en teken zelf wat vooraan staat.
- **Meerdere schermen**, elk met een eigen wallpaper.
- **Kwaliteit of batterij**: kies Batterij, Gebalanceerd of Kwaliteit, of stel zelf de scherpte en het aantal beelden per seconde in. Wordt je Mac warm, dan speelt Velieko vanzelf lichter.
- **Jouw regels**: dempen of pauzeren als je een andere app gebruikt, een andere app geluid maakt, een app het scherm vult, je op batterij werkt of in de energiebesparingsstand, het scherm vergrendeld is of je weg bent. Je kunt ook een regel maken voor één bepaalde app, zoals een game.
- **Thema's** voor het venster zelf: Blur, Frost & Snow, Space, Poollicht, Zonsondergang, Middernacht, Blauw en Groen, licht en donker.
- **Delen** met een code, link of bestand.
- **Staat in de menubalk**, niet in het Dock.
- **Bijwerken met één klik**, vanuit de menubalk.
- **Engels en Nederlands**, te kiezen bij Instellingen.

<img src="docs/images/sjablonen-nl.jpg" alt="De sjablonen">

## Meer apps

Velieko hoort bij een familie van kleine, gratis apps voor je Mac. Ze hebben dezelfde stijl en werken samen.

**Probeer [Nuviko](https://github.com/catelixs/Nuviko)** (bèta): daarmee installeer en update je ze allemaal met één klik, en na Nuviko zelf zie je de waarschuwing van macOS niet meer.

| App | Wat het doet |
|---|---|
| [**Curviko**](https://github.com/catelixs/Curviko) | Maak je cursor van jezelf: eigen cursors, sporen, klikeffecten en een vriendje dat je muis volgt. |
| [**Widiko**](https://github.com/catelixs/Widiko) | Widgets die je zelf ontwerpt: klokken, weer, agenda, foto's en meer. |
| **Ikooniko** | Binnenkort: maak je iconen van jezelf: andere iconen, gekleurde mappen en pakketten voor je hele Mac. |
| **Dockiko** | Binnenkort: maak je Dock van jezelf. |

## Privacy

Geen account, geen advertenties, geen tracking. Je video's en foto's blijven op je Mac; de plek waar een foto is gemaakt, gaat niet mee in de kopie die Velieko bewaart. Velieko kijkt één keer per dag op GitHub of er een nieuwe versie is; dat kun je uitzetten. Hij installeert die alleen als je op **Nu bijwerken** klikt. Zet je het weer aan, dan vraagt Velieko [Open-Meteo](https://open-meteo.com) om het weer in de plaats die je hebt ingetypt; verder wordt er niets meegestuurd. Verder gaat de app alleen online als jij een gedeelde link opent.

## Verwijderen

Kies in Velieko **Lockscreen**, zet de schakelaar uit en klik op **Bewaar**; doe hetzelfde met **Screensaver**. Zet daarna bij **Instellingen** **Open als ik inlog** uit. Je eigen achtergrond en screensaver komen dan terug. Stop de app en sleep hem naar de prullenmand. Je video's en foto's staan in `~/Library/Videos/Velieko`, de instellingen in `~/Library/Application Support/Velieko`.

## Zelf bouwen

Xcode is niet nodig, alleen de Command Line Tools (`xcode-select --install`):

```bash
git clone https://github.com/catelixs/Velieko.git
cd Velieko
./Scripts/build-app.sh
open Velieko.app
```

Meer techniek staat in [docs/ONTWIKKELING.md](docs/ONTWIKKELING.md).

## Steunen

Velieko is gratis en blijft gratis. Vind je het leuk, dan kun je [ons op een koffie trakteren via Ko-fi](https://ko-fi.com/catelixs).

## Licentie

De code valt onder de [MIT-licentie](LICENSE): gebruik, verander en deel hem zoals je wilt, zolang de licentietekst erbij blijft.

De meegeleverde wallpapers vallen daar niet onder:

| Sjabloon | Maker | Licentie |
| --- | --- | --- |
| Bosweg | John Towner | [Unsplash-licentie](https://unsplash.com/license) |
| Poollicht, Blauwe planeet | [NASA, Expedition 67-68](https://images.nasa.gov/details/jsc2023m000111_Earth_in_4K_Space_Station_Expedition_67_68_Edition) | [NASA-media, geen auteursrecht](https://www.nasa.gov/nasa-brand-center/images-and-media/) |
| Bergmeer | [Glacier National Park (NPS)](https://commons.wikimedia.org/wiki/File:Sunrise_at_Swiftcurrent_Lake_%2826145798446%29.webm) | Publiek domein |
| Waterval | [Leonhard Lenz](https://commons.wikimedia.org/wiki/File:Geroldsauer_Wasserfall_2020-03-13.webm) | CC0 |
| Grand Canyon | [Grand Canyon National Park (NPS)](https://commons.wikimedia.org/wiki/File:B-roll_Video_-_Time-lapse_of_Clouds_over_the_Canyon_-_November_20,_2025_%2855087231001%29.webm) | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/deed.nl) (ook gemarkeerd als publiek domein, als werk van de Amerikaanse overheid) |
| Bergwolk | [Stepleton](https://commons.wikimedia.org/wiki/File:Lenticular_cloud_over_Longs_Peak,_Colorado_(time_lapse).ogv) | CC0 |
| Mistige rivier | [Digitura](https://commons.wikimedia.org/wiki/File:Misty_river.webm) | CC0 |
| Onweer | [NathanScientific](https://commons.wikimedia.org/wiki/File:Lightning_storm_over_Colorado,_USA.ogg) | CC0 |
| Lavameer | [Hawaiʻi Volcanoes National Park (NPS), J. Wei](https://commons.wikimedia.org/wiki/File:HAVO_20230607_timeplapse_LAVA_LAKE_VIDEO_J_Wei_(52958939258).webm) | Publiek domein |
| De zon | [NASA's Scientific Visualization Studio/SDO](https://science.nasa.gov/svs/sdo-video-toolkit/) | [NASA-media, geen auteursrecht](https://science.nasa.gov/svs/svs-faq) |
| Zwart gat | [NASA's Goddard Space Flight Center/Jeremy Schnittman](https://science.nasa.gov/svs/black-hole-accretion-disk-visualization) | [NASA-media, geen auteursrecht](https://science.nasa.gov/svs/svs-faq) |

Bergdag, Woestijnduinen, Kalme zee en Kleurgolven worden door Velieko zelf getekend en horen bij de code.

Het weer komt van [Open-Meteo.com](https://open-meteo.com/) ([CC BY 4.0](https://open-meteo.com/en/licence)), en plaatsen worden gevonden met plaatsnamen van [GeoNames](https://www.geonames.org/) ([CC BY 4.0](https://creativecommons.org/licenses/by/4.0/deed.nl)).

De video's zijn bijgesneden, lichter gemaakt en tot naadloze lussen verwerkt. NASA en de National Park Service hebben niets met Velieko te maken en bevelen het niet aan.
