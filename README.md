<p align="center"><img src="assets/logo.png" width="160" alt="Ylialkemisti holding a wand and a Sädekivi, blushing"></p>

# Spells to Pleasure

*Feel the power inside you.*

A Noita mod for [Buttplug.io](https://buttplug.io/): your toys react to what
happens in the game. Wand shots tick, explosions roll through the toy, the
ground shakes when the Holy Mountain collapses, water laps around you, and
dying fades out in a slow, somber wave.

It talks to [Intiface Central](https://intiface.com/central/), so it works with
any vibrating toy Intiface supports, and with several toys at once, each with
its own settings. You can even use a normal gamepad: Intiface supports
Xbox-compatible controllers on Windows. It runs on Windows and on Linux
through Proton.

> **Beta.** Tested on Windows. Linux through Proton should work but hasn't
> been tested yet. The patterns are made for vibration motors. Toys that
> rotate or thrust do that too, following the vibration; other features,
> such as heating, sensors or strokers that move to a position, aren't used.
> Reports are very welcome: see [Reporting problems](#reporting-problems).

Wherever the game has its own number for something (how hard an explosion
shakes the screen, how charged your wand is, how far you fell), the mod uses
that number, so what you feel matches what you see.

## Quick start

1. **Get the files.** Download the zip from the latest release and unpack the
   `spells_to_pleasure` folder into Noita's `mods` folder, so you have
   `.../Noita/mods/spells_to_pleasure/mod.xml`.
   - Steam on Windows: `C:\Program Files (x86)\Steam\steamapps\common\Noita\mods\`
   - Steam on Linux: `~/.local/share/Steam/steamapps/common/Noita/mods/`
   - From a git clone, name the folder `spells_to_pleasure`:
     `git clone <repo url> spells_to_pleasure`
   - Updating from a version called Noita Haptics: delete the old
     `noita_haptics` folder. The first start copies its settings over.
2. **pollnet is included.** The mod talks to Intiface through
   [pollnet](https://github.com/probable-basilisk/pollnet) (MIT licensed); its
   32-bit Windows DLL ships in `bin/pollnet.dll`. The same DLL works on Linux,
   since Noita runs as a Windows game under Proton.
3. **Start Intiface Central.** Connect your toy, then press **Start Server**.
   (Linux: Flathub `com.nonpolynomial.intiface_central` or AUR `intiface-central`.
   It also runs on your phone; see [Intiface on your phone](#intiface-on-your-phone).)
4. **Enable the mod.** In Noita's **Mods** menu, set **Unsafe mods** to
   **Allowed** (the mod needs it to talk to Intiface), enable **Spells to Pleasure**,
   accept the prompt, and restart if asked.
5. **Play.** Messages in the bottom-left corner tell you when Intiface and the
   toy are connected. Press **Home** to feel a test buzz.

## What you feel

| Event | How it feels |
| ----- | ------------ |
| Wand shots | A short tick, stronger for spells with more damage, bigger explosions or more recoil, and for multicasts. Lightning bolts crack hard through both motors, with a short roll of thunder after. Tentacle spells uncoil, snap and writhe, and so do the tentacles an Eldritch Portal sends out. Sawblades (the disc spells, yours or not) whir as they come close, the Giga and Omega discs hardest. Spiral Shot hums low as it swirls past. Chain Bolt zaps every time it jumps to a new target. |
| Explosions | Anything that explodes on screen, yours or not, sized by the game's own screen shake and its distance. It lands on one motor and rolls to the other; rockets and bigger leave a rumble rocking between them. |
| Earthquakes, fungal shifts and big events | A tremor for the game's long screen shakes: the Holy Mountain collapsing, meteor and other rains, boss attacks, the Earthquake spell. A low, grinding churn while a black hole is eating through the world on screen, and smooth outward swells while a white hole pushes it away. A deep, heaving rumble when a worm comes near, harder for bigger worms, and while Matosade rains them down. A fungal shift sways woozily between the motors for a few seconds, swaying faster as it goes. |
| Kicks and thrown tablets | A medium punch when Minä's kick connects with a creature, item, prop or rock. With the Telekinetic Kick perk: a soft swell when an object lifts, and a whoosh when it's thrown. A thrown tablet that hurts something lands a hard smack, harder the more damage it does. |
| Landing | A low thud sized by how far Minä fell. Small hops don't count. |
| Liquids | A soft splash with ripples when falling in, then a slow wave while you're in it: deeper and slower with your head under, slower in oil, fizzy in acid. A Sea spell filling up nearby rolls in heavy swells that grow as it fills, and standing under a rain cloud patters with drops (a thundercloud rumbles too). |
| Fire nearby | A low, flickering hum with scattered crackles while things burn around you, growing with how much is on fire. It stays under the other feels, and stops while Minä is burning, since the burn damage plays then. |
| Damage | A spike sized by how much health the hit took. |
| Low health and air | A heartbeat below 25% health, faster as it drops. When your air runs low under water, a drowning countdown: two notes alternating between the motors, faster and stronger until you surface. |
| Electricity | Holding an Electric Charge wand in liquid: a buzz that grows and flickers faster with the game's charge counter, then a hard jolt when it zaps. Near a plasma beam, yours or the world's: a hot sizzle that rises sharply as you get closer to the beam. |
| Circle spells, other fields and orbs | Each Circle spell has its own gentle feel as you come close: Fervour throbs, Buoyancy floats, Shielding hums, Stillness ticks now and then, Displacement flickers between the motors, and so on. A little stronger while you stand inside one. The other fields have their own feels too: the Powder Vacuum Field rasps, the Liquid Vacuum Field gurgles, the Projectile Gravity Field swings slowly from motor to motor, the Projectile Thunder Field crackles and the Projectile Transmutation Field bounces softly. The Vacuum Field, which pulls you in, draws again and again and plays harder than the rest. An orb lying nearby hums low and slowly swells, stronger as you get close. |
| Being teleported | A sudden, strong jolt that fades over about a second when something moves you: Teleportitis, portals, Swapper, an enemy. Longer jumps hit harder. Your own Teleport Bolt only gives its cast tick. |
| Gold | A short, bright "ba-ding" when you pick up gold, a bit brighter for big nuggets. A stream of pickups bings a few times a second at most, and softer while it lasts. |
| Death | A slow, somber wave of fading echoes. |
| Inventory clicks | Optional, off by default (turn it up per toy in the [Toys] panel): short clicks when you open the inventory, move spells or switch wands. Nice for letting spectators feel your wand building. |
| Screen-shaking enemy shots | A light kick when an enemy fires a rocket or the like. |

Toys with two motors split the work: one plays the steady feel (rumbles,
waves, heartbeat), the other the short hits. A toy with one motor plays
whichever is stronger at the moment.

When lots goes on at once, the steady feels (liquids, holes, beams, circles,
worms...) don't all stack up: the two strongest play in full and a third
faintly, so you can still tell what's happening.

## Controls

| Key  | Does |
| ---- | ---- |
| Home | Test buzz on every toy: one long buzz on the steady motor, then two short ones on the hits motor. Also turns the mod back on after End. |
| End  | Stop: every toy stops at once and the mod stays muted until you press Home (or a toy's Test button). |

If the keys don't work, open the inventory: the status line appears in the
bottom-right corner with **[Toys]**, and each toy has its own **[Test]**
button in that panel. The status line only shows while the inventory is open,
unless you turn on **Status line outside the inventory** in the settings.

Toys also go quiet while the game is paused (a setting), and stop when Noita
closes.

## Per-toy settings

This is where you set how strong each kind of event is. Open the inventory
and click **[Toys]**. You get one row per toy and one column per kind of
event (hover an icon to see its name):

- **Cells**: left click +10%, right click -10%; hold the button to keep going. Shift+left click turns the
  effect off for that toy, and back on. Shift+right click puts it back to the
  default. White numbers are set for that toy, grey ones are the defaults
  (100% for events; inventory clicks, the idle hum and the boost start off), and "-"
  means off.
- **All**: the toy's overall strength, on top of Maximum intensity.
- **Hits on**: which motor plays the short hits, on toys with two motors.
  If the Home test shows the long buzz on the motor you'd rather have for
  hits, switch it here.
- The clicks column is **inventory clicks**, then the **idle hum**, a
  gentle constant buzz while playing, and the last one is the **low-end
  boost**: anything that plays starts from that level instead of from zero.
  It helps gamepads and other motors that barely move when run softly.
  Silence stays silent. If everything feels weak, first check **Maximum
  intensity** in Mod Settings (60% by default).
- The last column is **rotation and thrusting**, for toys that have them:
  they follow whichever vibration motor is busier, spinning up quickly and
  winding down over about half a second. 0 keeps the toy still while it
  vibrates. The line under a toy's name says if it rotates or thrusts.
- **[Mute]**: silences only that toy until you click it again or restart
  the game. **End** stops every toy at once.
- **[Test]**: buzzes only that toy, so you can tell the rows apart.
- The small bars left of each name show what its motors are doing right now.

Toys are remembered by the name Intiface shows (you can rename them in
Intiface). Toys that aren't connected stay listed in grey, with their settings
kept.

**Sharing settings:** click a toy's name to pick it, then **[Copy code]** puts
its settings on the clipboard as a short code like `NH1-AAAAAAA62K2K`. To use
someone's code, copy it, pick your toy and click **[Paste code]**. **[Reset]**
puts the picked toy back to the defaults.

**Idle pattern:** instead of a steady hum, the idle hum can follow a shape you
draw. Pick a toy and click **[Idle pattern]**. Hold the left mouse button and
draw across the box: left to right is time, height is strength, and the top
is the toy's idle level. On a toy with two motors, the right mouse button
draws a second line for the hits motor (blue), which is otherwise quiet
while idle. The low-end boost raises the top but keeps the drawing's whole
shape, so low parts can still go quiet. The toy plays the drawing while the editor is open,
so you can feel it as you go (if its idle hum is off, it plays here only).
**Loop** sets how long one pass takes, from half a second to 8 seconds, and
the joins between steps can be **Raw** (steps as drawn), **Bumpy** (straight
lines) or **Smooth** (slightly rounded, the default). Bumpy and Smooth also
soften the jump from the end of the loop back to its start. **[Steady]**
removes the pattern. A gold corner on the idle cell means the toy has one,
and it goes along in the share code.

## Mod settings

Under **Mods > Mod settings**. These apply to every toy; event strengths are
per toy, in the [Toys] panel above.

- **Intiface address**: where Intiface's server is. Leave it as
  `ws://127.0.0.1:12345` when Intiface runs on the same computer; set it to
  your phone's address when it runs there. A new address is used as soon
  as you leave the settings, without restarting.
- **Maximum intensity**: a hard cap on everything the mod sends. Default 60%.
- **Updates per second**: how often toys get new commands (default 10). Lower
  it if a toy keeps dropping its Bluetooth connection.
- **Keep feeling the world after death**: explosions and screen-shaking shots
  keep coming through behind the game-over screen.
- **Smoothing: ramp-up** (0 to 1 s) and **fade-out** (0 to 2 s): glide between
  levels instead of jumping. Stopping and pausing still cut off at once.
- **Same on both motors**: drive both motors with everything.
- **Stop when paused**, **Status line outside the inventory**.
- **Log events**: writes every event to `haptics_log.txt`, for troubleshooting.

## Intiface on your phone

Bluetooth from a PC across the room can be patchy, especially once the toy is
in a body, which absorbs the signal. Intiface Central also runs on Android and
iOS, and a phone near you usually keeps a much steadier connection, with no
noticeable extra lag.

1. Install Intiface Central on the phone, pair the toy there and start its
   server. Its **Listen on all network interfaces** setting (in the engine
   settings) lets the PC connect; on phones it's on by default.
2. Keep the phone and the PC on the same network.
3. In Noita's Mod settings, set **Intiface address** to the phone's IP
   address on that network, with Intiface's port, for example
   `ws://192.168.1.50:12345`. The phone's Wi-Fi details show its IP address.

## Troubleshooting

- **"needs unsafe mods"**: set **Unsafe mods** to **Allowed** in the Mods menu.
- **"could not load bin/pollnet.dll"**: the DLL is missing, in the wrong
  folder, or the 64-bit build.
- **"can't reach Intiface"**: Intiface isn't running, its server isn't
  started, or the address is wrong. The mod keeps retrying every 5 seconds.
- **The toy keeps disconnecting**: move the Bluetooth adapter or phone closer,
  or lower **Updates per second**. When a toy drops, the mod asks Intiface to
  look for it again, so it comes back without restarting anything.
- Every Haptics message also goes to `haptics_log.txt` in the mod's folder
  (`Noita/mods/spells_to_pleasure/`).

## Reporting problems

Open an issue with what happened, your setup (Windows or Linux, toy, where
Intiface runs) and `mods/spells_to_pleasure/haptics_log.txt`, written with
**Log events** turned on. The issue form asks for all of it.

Note: the mod can't go on the Steam Workshop. It needs unsafe mods to talk to
Intiface, and Noita's Workshop doesn't take mods that ask for that, so it's
installed by hand from the releases here.

## Developing

`luajit tests/run_tests.lua` (run from this folder) runs the mod against a fake
Intiface server with stubbed Noita functions. No game or toy needed. GitHub
Actions runs them on every push. Pushing a tag like `v0.4.0`, or publishing a
release on GitHub with a new tag, also builds the mod zip and attaches it to
the release (a tag with a dash, like `v0.4.0-beta.1`, makes a pre-release).

How it hears about things, in short: hook scripts on the player for shots and
damage; a marker in the kick list for kicks; a watch on on-screen projectiles
and explosive props for explosions; one line in front of each vanilla script
that shakes the screen for earthquakes; and Minä's own components for landing,
liquids, air, gold and the wand's electric charge.

Files:

- `init.lua`: Noita callbacks, keys, settings, pause and death handling
- `files/buttplug.lua`: Buttplug client (spec v3: handshake, device list, ScalarCmd, ping, reconnect)
- `files/haptics.lua`: the vibration engine: two channels, envelopes and every effect's pattern
- `files/world_watch.lua`: on-screen explosives, screen-shaking shots, the Earthquake spell, black and white holes, plasma beams, sawblades, the wand's electric charge
- `files/body_watch.lua`: Minä landing and being in liquids
- `files/shake_hook.lua`: the line put in front of the game's screen-shaking scripts, and their list
- `files/kick_marker.xml`, `files/kick_marker.lua`: spawned by the game at the kick point; checks what the kick hit
- `files/ui_watch.lua`: inventory open/close, slot changes and wand switching
- `files/player_shot.lua`, `files/player_damage.lua`: hook scripts on the player, reporting through game globals
- `files/profiles.lua`: per-toy settings, their storage and share codes
- `files/panel.lua`, `files/ui/`: the [Toys] panel and its icons
- `files/clipboard.lua`: Windows clipboard through FFI, for share codes
- `files/pollnet_ffi.lua`: FFI binding for pollnet's WebSocket client
- `files/json.lua`: small JSON encoder/decoder

## License

The mod's code is MIT licensed, see [LICENSE](LICENSE). `bin/pollnet.dll` is
[pollnet](https://github.com/probable-basilisk/pollnet), also MIT licensed
([bin/pollnet_LICENSE.txt](bin/pollnet_LICENSE.txt)).

The logo and social preview in `assets/` are edited from Noita's own sprites
(the Ylialkemisti, a wand and the Sädekivi), which belong to Nolla Games. They are not
covered by the MIT license.

Spells to Pleasure is an unofficial fan mod. It is not made, endorsed or
supported by Nolla Games. Noita and its art belong to Nolla Games.
