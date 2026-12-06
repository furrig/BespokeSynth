# What's new in this build (main-custom)

This build is Bespoke Synth from the official `main` branch, up to commit `9f899d1f` "add precompiled headers file to speed up bespoke compile across all platforms (#2199)" from December 4, 2026. It adds the fixes and small improvements below.

The circle sequencer snapshot fix that used to be listed here is now part of the official build (#2128).

---

## Sequencing & sync

### MIDI clock out stays in sync with external gear
**Module:** `clockout`

Two fixes for sending tempo to drum machines, hardware sequencers or other apps:

- **Correct tempo in every time signature.** MIDI clock is always 24 pulses per quarter note. Before, in time signatures like 6/8 or 7/8, the clock ran at the wrong speed. It now matches Bespoke's tempo in any time signature. The multiplier setting (½×, 2×, …) still works as before.
- **Devices start exactly on the downbeat.** When you start the clock, the "start" message is now sent just before the first pulse of the bar. External devices start on beat 1 instead of one pulse late.

### Bass line sequencer step controls show the right notes
**Module:** `basslinesequencer`

The note dropdowns, velocity squares and tie checkboxes under the piano roll could disagree with what the sequencer plays:

- **After opening a patch,** the note dropdowns showed names for the wrong octave, for example G#0 for a step that plays A0. They now show the notes that play.
- **Dragging a note** up or down in the piano roll now updates its dropdown. **Quick-clicking a note to erase it** now empties its velocity square.
- **The `edit step` controls** (the extra velocity square, `tone_edit` and `tie_edit`) stay on the chosen step. Before, clicking in the piano roll, the arrow keys, `clear`, `<` / `>` and `randomize` filled them with another step's values, and touching one of them then copied those values onto the chosen step.
- Fixed a possible crash with a 128-step pattern on its last edit page.

A guide to editing this module with the mouse and keyboard (velocities, ties, `edit step`) is in [basslinesequencer.md](basslinesequencer.md).

---

## Scripting (`script` module)

### Notes received by a script now include pan
The `on_note` function can now receive the pan of each incoming note:

```python
def on_note(pitch, velocity, pan):
    me.output(f"{pitch} {velocity} {pan}")
```

Existing scripts that use `on_note(pitch, velocity)` keep working unchanged. Add `pan` only if you need it.

### The loaded script file is remembered when you reopen a patch
Before, if a script was loaded from a file with **hotload** turned on, reopening the `.bsk` patch made Bespoke forget which file it came from. Hotload (editing the script in an external editor and having Bespoke reload it on save) stopped working until you loaded the file again by hand.

The patch now remembers the script file, so hotload keeps working after you reopen it. The script dropdown also still points to the right file when you've added or removed files in your scripts folder since saving.

### Scripts can find out more about modules and controls
New Python functions tell a script what it's working with:

- **`module.get(name).get_type()`** returns a module's type (`oscillator`, `notesequencer`, …), even after the module was renamed. **`get_category()`** returns the category shown in the spawn menu (`synths`, `audio effects`, …).
- **`module.get(name).get_control_info("volume")`** describes a control: what kind it is (slider, checkbox, dropdown, button, text, grid), its current value, its range and the text Bespoke shows for it. For a dropdown or radio button it lists every option with the value it sets. A radio button that can have several options on at once (a `noterouter` or `pulserouter` with radiobuttonmode off) is marked `multiselect`: its value is a bitmask, and `set(n)` toggles option `n`. Before, a script only got a number and had to guess the rest.
- **`bespoke.get_controls(name, include_hidden=True)`** also lists controls that exist but aren't on screen right now, such as an oscillator's envelope sliders when the envelope view is closed. Without `include_hidden`, it works as before.

### Scripts can list the modules they can create
Before, a script had to know a module's type name in advance to create it.

- **`bespoke.get_module_types()`** lists every module type the spawn menu offers: its type (`oscillator`, `notesequencer`, …), its category as the menu shows it (`synths`, `audio effects`, …), whether it's experimental, and whether it accepts audio, notes or pulses. The effects that only go inside an `effectchain` aren't in it: `effectchain.get_effect_types()` lists those.
- **`bespoke.get_tooltips_file()`** gives the path of the tooltips file chosen in the settings. It has a line for each module (`module~description`), followed by a line for each of its controls (`~control~description`), so a script can find out what a module or control does.

### Scripts can load plugins
Before, a script could only create an empty plugin module; picking the plugin had to be done by hand from the menu.

- **`bespoke.get_plugins()`** lists the plugins Bespoke has scanned, as the plugin menu shows them: name, maker, format, category, and whether it's an instrument or an effect.
- **`module.create_plugin("ValhallaSupermassive", x, y)`** creates a plugin module with that plugin in it. Give the plugin's name (or part of it) or its identifier from `get_plugins()`. If the name matches several plugins, the error lists them so you can pick one.
- Plugins take a moment to load. **`vstplugin.get(name).get_plugin_status()`** tells a script whether the plugin is still loading, ready, or failed (and why).

### Scripts can add and remove cables
Before, a script could only replace the first cable of a module's output. It couldn't add a second cable or remove one, so a sequencer couldn't play two synths at once.

- **`module.get(name).add_target("synth2")`** adds a cable from the module to `synth2`, keeping its existing cables. Give an output number as a second argument for modules with several outputs. It returns `False` if that cable already exists, and an error if the target can't receive that kind of signal.
- **`remove_target("synth2")`** removes that one cable, and **`clear_targets()`** removes every cable of an output.
- **`get_outputs()`** lists a module's outputs: what kind of signal each one sends (audio, notes, pulses, …), whether it's shown right now, and what it's connected to.

An audio output still goes to one module only, as when you patch by hand: to send audio to several places, use an `audiosplitter` or a `send`.

### Scripts can read and set a plugin's parameters
Before, a plugin's parameters could only be reached after picking each one by hand in the plugin module's "show parameter" menu.

- **`vstplugin.get(name).get_parameters()`** lists every parameter of the loaded plugin: its name, its value from 0 to 1, and the text the plugin shows for it (`25.0 %`, `1/16`, …). For a parameter with fixed choices, it also lists the choices. VST3 plugins never hand that list over to Bespoke, so when a parameter has 64 choices or fewer, the plugin is asked for the text of each one (Kilohearts Trail Bender's `LFO Waveform` lists `Sine`, `Triangle`, `Square`…, for example). A plugin that declares a choice as a continuous 0 to 1 value, like Valhalla Supermassive's `Mode`, still shows only its current choice.
- **`set_parameter(index, value)`** sets a parameter, with a value from 0 to 1. **`get_parameter(index)`** reads a single one.

### Scripts can read the text of any value of a plugin parameter
**Module:** `vstplugin`

**`vstplugin.get(name).get_value_texts(index, values)`** gives the text the plugin shows for each of the values (0 to 1), without changing the parameter. Many plugins report choices such as a reverb mode or a delay's note value as continuous parameters, with no steps, so `get_parameters()` can't list their options. Reading the text across the range finds them. Plugins built on JUCE's older parameter API, such as Valhalla's, always answer the text of the current value.

### Scripts can type into text fields
**`module.get(name).enter_text("y=", "tanh(x*3)")`** types into a text field as if you had typed it and pressed Enter, so the module reacts: a `waveshaper` or `expression` uses the new formula, a `noteexpression` uses the new rule. Before, `me.set_text` changed the stored text only: the module didn't react and the field still showed the old text.

### Scripts can name snapshots
**`snapshots.get(name).set_label(index, "verse")`** names a snapshot of a `snapshots` module, and **`get_label(index)`** reads its name. Cables and value setters still pick snapshots by number, so renaming one doesn't change what they switch to.

### Scripts can spawn prefabs
- **`bespoke.get_prefabs()`** lists the prefab files in your `prefabs` folder, as the spawn menu shows them.
- **`module.create_prefab("drumsequencerGM.pfb", x, y)`** spawns one, as if picked from the menu. The `.pfb` is optional. The modules inside it are reached through the prefab's name, for example `prefab~drumsequencer`. A name that isn't in the folder gives an error instead of an empty prefab.

### Scripts can choose which module runs first on a beat
When several modules act on the same step, Bespoke runs them in order of their **transport_priority** (in the triangle menu; lower runs first, 100 by default). Before, only the menu could change it.

- **`module.get(name).get_transport_priority()`** reads it, and **`set_transport_priority(0)`** sets it, from -9999 to 9999. The value is saved with the patch, like when it's set from the menu.
- It only exists for modules that run on the transport (sequencers, arpeggiators, …): for other modules, `get_transport_priority()` returns `None` and `set_transport_priority()` gives an error.

For example, a sequencer that switches another sequencer's snapshots needs a lower priority than it. Otherwise the other sequencer's first step after the switch still plays the old snapshot.

### Scripts can read and write a dot sequencer's dots
**Module:** `dotsequencer`

Before, dots could only be drawn with the mouse.

- **`dotsequencer.get(name).get_dots()`** lists every dot: its column, its row, its velocity (0 to 1) and its length (how many steps it stretches past its own column, 0 for a single dot).
- **`set_dot(col, row, velocity, length)`** places or changes a dot. A velocity of 0 removes it. **`clear()`** removes every dot.
- **`get_cols()`** and **`get_rows()`** give the size of the grid, and **`get_row_pitch(row)`** the pitch a row plays.

### Scripts can read and write any module's grid
Many modules keep their pattern in a grid: the chorder's chord shape, the note sequencer, step sequencers, pulse sequences, the control sequencer and others. Before, a script could only reach a grid through `set`, which writes a single cell that the script can't choose.

- **`module.get(name).get_grids()`** lists the module's grids, with their size. `bespoke.get_controls` doesn't list grids.
- **`get_grid(path)`** gives the size of the grid (`cols`, `rows`) and every cell, from 0 to 1, as `cells[row][col]`. `path` is the grid's control name, usually `uigrid` (`notegrid` and `velocitygrid` in a note sequencer). `get_control_info` reports these controls as kind `grid`.
- **`set_grid_cell(path, col, row, value)`** sets one cell, as a click would: the module updates from it. It returns the cell's value afterwards, which the module may have changed. For example, a control sequencer snaps it to its steps.
- **`set_grid(path, cells)`** writes the whole grid in the same layout and returns it.
- What a row and a cell mean depends on the module. In a note sequencer's `notegrid`, row 0 is the lowest pitch (drawn at the bottom) and the cell is the note's length. In most other grids, row 0 is the top row.

### Scripts can add, remove and reorder the effects of an effect chain
**Module:** `effectchain`

Before, a script could only add an effect by choosing it in the chain's menu and pressing its spawn button, which only appears once the window has redrawn. Removing and reordering didn't work at all: every effect's `<`, `>` and `x` buttons have the same names, so a script always reached the first effect's.

- **`effectchain.get(name).get_effects()`** lists the effects in the order the audio goes through them: their index, name, type and dry/wet mix. An effect's controls are `<chain>~<effect name>~<control>`, its dry/wet is `<chain>~mix<index>`.
- **`add_effect(type)`** adds an effect at the end, like the spawn button, without waiting for a redraw. It returns the new effect. A second effect of the same type is named `delay2`, and so on. **`effectchain.get_effect_types()`** lists the types.
- **`remove_effect(name)`** removes an effect. The ones after it move up, and their `mix` controls with them.
- **`move_effect(name, index)`** moves an effect to a place in the order (0 is first). It keeps its settings and its mix.
- Removing an effect while the Push 2 shows it no longer leaves the Push 2 on the removed effect.

### Fixed crashes when scripts used plugin, sampler and drum modules
Once a script had used the Python functions for plugin modules (`vstplugin`), `sampleplayer`, `midicontroller`, `drumplayer` or `beats`, the general module functions on those modules could read the wrong data and crash Bespoke, for example right after creating a plugin. They now work correctly.

### Script editor improvements
- **Select text with the mouse.** Click and drag to select code, just like in any text editor. If you drag past the top or bottom edge, the code keeps scrolling, faster the further away the mouse is. **Double-click** selects a word, and **triple-click** selects the whole line. Keep the mouse button held after a double- or triple-click to extend the selection word by word or line by line. **Shift-click** extends the current selection.
- **Page Up / Page Down** move through the code one screen at a time. Hold **Shift** to select text while doing so.
- **The scrollbars can be dragged.** Grab a scrollbar to scroll through long or wide scripts, or click anywhere along it to jump there. Scrollbars are twice as thick as before, so they're easier to see and grab, and they light up when the mouse is over them. Clicking a scrollbar keeps your text selection.
- **Fixed syntax colouring with special characters.** A non-English character, an accent, an emoji or a long dash (—) in a script used to scramble the colours for the rest of the script, and some characters were missing from the screen. All text now shows correctly with the right colours.

---

## Interface

### Bass line sequencer has tooltips
**Module:** `basslinesequencer`

With tooltips on (F1), the controls now have tooltips, and hovering the module's title bar lists the mouse and keyboard actions of the piano roll and of the velocity squares under it. Before, they all said "no tooltip found".

### Prefab title bars show their own name
**Module:** `prefab`

Every prefab's title bar used to say "prefab", even after you renamed it, so you couldn't tell several prefabs apart. The title bar now shows the prefab's actual name (for example `drums: mykit` or `prefab2`).

### New shortcut to open the console: Cmd-K
On many non-US keyboards (French, German, …) the **`** key used to open the console is hard to reach. **Cmd-K** now opens the console too.

Also, keyboard shortcuts that use **Cmd** no longer:
- start typing a value into the slider or text field under the mouse
- play notes on a keyboard module under the mouse.

### Copy the path of what's under the mouse: Cmd-Shift-C
Hover over a control or a module and press **Cmd-Shift-C** to copy its path to the clipboard, for example `oscillator~volume` for a control or `oscillator` for a module. You can then paste it anywhere, including other apps. This also works while you're typing in the script editor.

**Cmd-C** over a control still copies its value, as before. In the script editor, **Cmd-Shift-V** still types the hovered path straight into the code.

---

## Stability (macOS)

### Fixed crashes with some VST3 plugins
Some VST3 plugins made with a different version of the same audio framework Bespoke uses (for example the **gearmulator** synths) could crash Bespoke as soon as they were loaded. Bespoke and those plugins no longer interfere with each other, so these plugins load and run normally.

### Fixed a hang when quitting
Since the "all input" MIDI option was added upstream, quitting Bespoke could freeze it. The app never closed and used 100% CPU until you force-quit it. Bespoke now quits normally.

---

## Installing this build (macOS)

The install script builds the app from source and installs it as **BespokeSynth Custom** in `/Applications`, alongside the official **BespokeSynth**. The official app isn't modified. Both can be installed together, and Spotlight and the Dock show them under their own names.

The script installs nothing system-wide. The Python it needs is the same python.org Python 3.10 the official app uses. It's downloaded and unpacked inside the repository, under `ignore/`, then copied into the app.

### What you need first
- **Xcode Command Line Tools**: `xcode-select --install`, or the full Xcode
- **CMake**: `brew install cmake` with [Homebrew](https://brew.sh), or the installer from cmake.org
- An internet connection the first time, to download Python 3.10 and the script autocomplete package (jedi)

### First install
```sh
git clone --recurse-submodules -b main-custom https://github.com/furrig/BespokeSynth.git
cd BespokeSynth
scripts/install_custom_mac.sh
```

If you already have a clone, switch it to this branch and fetch the libraries first:
```sh
git checkout main-custom
git pull
git submodule update --init --recursive
scripts/install_custom_mac.sh
```

The first build takes a while. Later runs only rebuild what changed.

### Updating
Quit BespokeSynth Custom, then run:
```sh
git pull
git submodule update --init --recursive
scripts/install_custom_mac.sh
```

### Good to know
- If BespokeSynth Custom is running, the script stops without changing the installed app. Quit the app and run the script again.
- The build uses 10 parallel jobs. On a machine with less memory or fewer cores, use fewer jobs, for example `JOBS=4 scripts/install_custom_mac.sh`.
- Your settings, layouts and saved patches are shared with the official app: both use the `Documents/BespokeSynth` folder.
- Like the official app, the installed app leaves out the type hints that script autocomplete (jedi) ships for third-party Python packages Bespoke doesn't include, about 5000 files. Autocomplete for Python's own modules works as before.
- To uninstall, delete `/Applications/BespokeSynth Custom.app`. The build files are in `ignore/` inside the repository, and you can delete them too.
