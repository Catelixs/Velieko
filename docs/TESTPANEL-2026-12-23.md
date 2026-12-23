# Testpanel Velieko, 23 december 2026: Emma, Milan en Noah

Tweede ronde voor Velieko. De eerste ronde stond in Nuviko (`Nuviko/docs/TESTPANEL-2026-12-23.md`), met V-01 en V-02.
Een volgende ronde vergelijkt hiermee.

## Hoe er getest is (eerlijk)
- **Echt uitgevoerd:** Velieko 1.5.0 (build 29), de echte app in Programma's, en de debug-build op een aparte testmap.
  - 31 testgroepen van de app zelf, met samen ruim 600 controles. Ze klikken echt in het venster.
  - Een stresstest met 1500 stappen, in 3 verschillende volgordes.
  - Twee nagebootste schermen.
  - Metingen met `ps`, `top` en `leaks`, en schermafbeeldingen van het venster en het bureaublad.
- **Nuviko:** alleen het venster bekeken zoals het openstond, en de koppeling gecontroleerd (`links.json`). Nuviko zelf is getest
  in de ronde van de Nuviko-chat.
- **Niet getest:**
  - het lockscreen (op verzoek van de eigenaar)
  - echt twee monitoren (alleen nagebootst)
  - het afspelen zonder Energiebesparing in de echte app (die stond aan)
  - een update van 1.4.1 naar 1.5.0 via de app zelf
  - een volle schijf
- **De meningen van Emma, Milan en Noah zijn een simulatie**, gebaseerd op wat echt gezien en gemeten is.

## Metingen (echte app, video speelt, Energiebesparing aan)
| Wat | Waarde |
|---|---|
| CPU van Velieko | 0,9–1,1 % |
| Geheugen | 69–94 MB |
| Lekken | 0 |
| Wallpaper beweegt echt | ja (twee schermafbeeldingen verschillen) |
| Gegevens op schijf | 77 MB instellingen en lockscreen, 311 MB eigen video's, 11 MB lichtere kopieën |

## Gevonden problemen
| ID | Wie | Prioriteit | Probleem | Status |
|---|---|---|---|---|
| V-01 | Noah | Klein | De download van 1.5.0 is 134 MB (1.4.1: 86 MB). Oorzaak: de 5 nieuwe video's (47 MB). | ✅ Deels: Mistige rivier is nu 9 in plaats van 24 MB, zonder zichtbaar verschil. De rest hoort bij de nieuwe wallpapers. |
| V-02 | Emma | Klein | De klok leest als "14:79". Oorzaak: de klok staat achter de witte bergtoppen, die de onderste rij van het pixel-lettertype bedekken. De 2 verliest zo zijn onderste streep. | Gesloten: de eigenaar zet de klok bewust een beetje achter de berg. |
| V-03 | Emma | Klein | Bij de eerste start staat onderin "The lighter version is ready", terwijl je nog niets hebt toegevoegd. Na te doen: lege map en Energiebesparing aan. | ✅ Opgelost: bij ingebouwde wallpapers geen melding meer. |
| V-04 | Noah | Klein | Een kapot `settings.json` wordt stil hersteld uit de reserve (`settings-damaged.json` blijft bewaard). Er komt geen melding. | ✅ Opgelost. Er wás een melding, maar een andere melding verving hem meteen, en zonder reservekopie kwam er geen. Nu blijft hij staan tot je weer bewaart, en is er ook een melding voor opnieuw beginnen. |
| V-05 | Emma | Klein | De aan/uit-schakelaar naast de naam van de wallpaper heeft geen woorden en geen uitleg. | ✅ Opgelost: uitleg bij de muis en voor VoiceOver. |

## Eindoordeel
- **Velieko:** klaar voor een beperkte bètatest. Alles is echt getest, zuinig en stabiel.
- **Wat een publieke release tegenhoudt:** de ad-hoc ondertekening. De eigenaar kiest bewust voor geen Apple-account. Daardoor geeft macOS meldingen bij de eerste keer openen en na elke update.
