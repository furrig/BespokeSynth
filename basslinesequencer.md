# Using the `basslinesequencer` GUI

A 303-style step sequencer: one note per step, with ties and accents. This guide is about editing it with the mouse and keyboard. Line numbers refer to `Source/BassLineSequencer.cpp` in BespokeSynth.

**Which build:** the official Bespoke Synth has a few display bugs in this module's step controls. They are fixed in the custom build (**BespokeSynth Custom**, branch `main-custom` of the fork), and proposed upstream on the branch `fix/basslinesequencer-step-controls`. Until that fix is in an official release, **use the custom build** to trust what the step controls show. See [Bugs fixed in the custom build](#bugs-fixed-in-the-custom-build).

## The module at a glance

From top to bottom:

1. **Settings rows:**
   - `interval`: step size (16n by default);
   - `length`: number of steps, up to 128;
   - `octave` and `notemode` (scale, chromatic, pentatonic, 5ths): which pitches the rows play;
   - `glide`: slide time in ms, shown in pitchbend mode only;
   - `clear` empties every step; `<` and `>` shift the whole pattern one step;
   - `glidemode`: pitchbend, legato or slideCC;
   - `edit page`: which 16 steps the step controls below show;
   - `randomize`, and its settings `r density`, `r variety`, `r accents`, `r ties`.
2. **The note display:** a piano roll, one column per step, one row per pitch. A step's note is drawn as:
   - a white square for an accent;
   - a grey dot for a normal note;
   - nothing for a ghost note.

   A tie shows as a line joining the note to the next one.
3. **The step controls,** one column per step of the current edit page:
   - a small **velocity square**;
   - a **pitch dropdown**;
   - a **tie checkbox**.

   A rest's dropdown and checkbox are greyed out.
4. **`edit step`:** pick a step number to edit it with the extra square, dropdown and checkbox next to this slider.

**Tooltips:** with tooltips on (F1), hover the title bar for a short list of the note display's and velocity squares' mouse and keyboard actions below. Most controls also have a one-line reminder.

**Make the module taller first.** At its minimum height (156 px), the 22 pitch rows share about 54 px, about 2.5 px per row. Some of the mouse actions below need you to hover a note on its exact row, which is then nearly impossible. Drag the bottom-right corner down: at 450–500 px each row is about 16 px. Lowering `note_range` in the triangle menu also helps (fewer rows, taller each).

## Velocities

Each step has a velocity from 0 to 1; 0 is a rest. The note goes out at velocity × 127, so any value works. The GUI is built around three levels:

| Level | Value | Out of 127 | Shown as |
|---|---|---|---|
| ghost | 0.4 | 51 | nothing |
| normal | 0.75 | 95 | grey dot |
| accent | 1.0 | 127 | white square |

Anything above 0.75 counts as an accent and is drawn as one.

There are five ways to change a velocity:

1. **Click the left edge of the note** in the note display. Hover the note on its own row; the left 20% of the step highlights. Each click cycles normal → accent → ghost → normal.
2. **Return,** with the mouse over the step in the note display: switches between normal and accent. A ghost or any other value goes to normal first.
3. **Up / down arrows over the velocity square:** steps through off → ghost → normal → accent.
4. **Click the velocity square:** switches between rest and normal (0.75).
5. **Shift + click or shift + drag on the velocity square:** sets any value. The bottom of the square is 0, the top is 1. This is the only way to get a value between the levels, such as 0.87.

To make a step a rest: **right-click** it in the note display, or press **Delete / Backspace** with the mouse over it.

## Pitches

- **Click a row in a step's column** of the note display to put the note on that pitch. A rest becomes a normal note.
- **Hold and drag up or down** to move it.
- **Click the note itself** (the middle of it) and release quickly, within 200 ms, to erase it.
- **Up / down arrows,** with the mouse over the step in the note display: one row up or down. Add **Shift** to move one octave.
- **The pitch dropdown** under the step.

A step stores a row, not a pitch. Changing `octave` or `notemode` changes what every step plays.

On the official build, after opening a patch the dropdowns can name the wrong notes, and dragging a note doesn't update its dropdown. The note display always shows what plays. Fixed in the custom build (see below).

## Ties

A tied step holds its note into the next step instead of letting it end.

There are four ways to set a tie:

1. **Click the right edge of the note.** Hover it on its own row; the right 20% of the step highlights.
2. **Right arrow** sets the tie and **left arrow** clears it, with the mouse over the step in the note display.
3. **The tie checkbox** under the step.
4. **`\` (backslash),** with the mouse over the step: ties the step **and** fills the next step with the same pitch, at a velocity no higher than this one's and at most 0.75. That's exactly what's needed to hold a note through what was a rest.

**Shift + left / right arrow** moves the hovered note (pitch, velocity and tie) one step earlier or later.

### What a tie does, by glide mode

| `glidemode` | Tie to a different pitch | Tie to the same pitch |
|---|---|---|
| **pitchbend** | no new note: the held note slides to the new pitch over `glide` ms | no new note: the note simply carries on |
| legato | the new note starts before the old one ends, so a polyphonic synth plays a new attack | the note is cut (note-on, then note-off of the same pitch) |
| slideCC | like legato, after sending CC 102 for synths that slide on that CC | a second note-on of the same pitch, without a note-off |

With a polyphonic synth, such as Bespoke's `oscillator`, use **pitchbend**.

### When a tied note plays again

The next step plays its note again instead of holding when (line 514):
- its velocity is **higher** than the step before, or
- it's an **accent** (above 0.75).

So the step that holds a note needs a velocity of at most 0.75 (95), and no higher than the note it extends. The `\` key sets it that way.

A tie into a real rest (velocity 0) doesn't hold anything: the note ends there.

## Recipe: make a pattern legato

Here legato means no silence between notes: each rest holds the note before it, with the same rhythm and the same velocities on the notes that are played.

For each rest, hover the step **before** it in the note display and press **`\`**. That step gets a tie, and the rest becomes a held copy of its note.

```
step    0  1  2  3  4  5  6  7  8  9 10 11 12 13 14 15
before  A  .  A  A  .  A  A  .  A  .  A  A  A  .  A  A
after   A~ A  A  A~ A  A  A~ A  A~ A  A  A  A~ A  A  A     (~ = tie)
```

Use glidemode **pitchbend**. Each note now lasts until the next one starts; there are no short notes any more.

## Editing one step at a time: `edit step`

Next to the step controls, an extra column edits **one chosen step**:

| Control | What it is |
|---|---|
| `edit step` | slider from -1 to 15: which step of the current edit page to edit. -1 (the default) means none |
| the square under it (`gridsquare_edit`) | that step's velocity: it works like the step's own velocity square (click to switch between rest and normal, shift + drag for any value, up/down arrows for the levels) |
| `tone_edit` | that step's pitch |
| `tie_edit` | that step's tie |

- When you pick a step, its column in the note display pulses white. The three edit controls load that step's velocity, pitch and tie (line 1088).
- Changing an edit control writes to that step and to its own controls under the note display (lines 961, 1057, 1112).
- The step number is relative to the edit page: on page 1, `edit step` 0 is step 16.

**What it's for:** one fixed set of controls that can edit any step. It came with the Ableton Move integration (`abletonmovecontrol`, #1908). You can map these four controls to a hardware controller, for example with a `midicontroller`: one knob picks the step, the others set its pitch, velocity and tie. With the mouse, the step's own controls under the note display do the same thing directly.

**Caveats:**
- **Official build only: the edit controls go out of date after other edits.** Clicking in the note display, the arrow keys, `clear`, `<` / `>` and `randomize` all refresh every step control. That refresh wrongly includes the edit column too, so it fills the column with the 17th step of the page (step 16), not the chosen step. The column shows wrong values until you move `edit step` again, and changing one edit control then writes its displayed value to the chosen step. Fixed in the custom build: the edit column stays on the chosen step.
- **Snapshots store the edit controls too.** When `edit step` isn't -1, recalling a snapshot also sets `tone_edit`, `tie_edit` and the edit velocity, which write their stored values onto the chosen step. Keep `edit step` at -1 unless you're using it.

## Bugs fixed in the custom build

These happen on the official Bespoke Synth (up to at least upstream `8adb10ca`, December 2026). The custom build fixes all of them; the sound was never affected, only what the step controls show and what editing them writes.

| Bug on the official build | What you see | Custom build |
|---|---|---|
| **Wrong note names after opening a patch** | The pitch dropdowns keep the names of the default octave, for example G#0 for a step that plays A0. Picking a name in the dropdown then plays a different note than its name says. Workaround: change `octave` and set it back | names match what plays |
| **Dragging a note doesn't update its dropdown** | Drag a note up or down in the note display: it plays the new pitch, but the dropdown under it still shows the old one | the dropdown follows |
| **Quick-click erase leaves the velocity square lit** | Erase a note with a quick click: the step becomes a rest, but its velocity square still shows the old velocity | the square empties |
| **The `edit step` column goes out of date** | See the caveat in [Editing one step at a time](#editing-one-step-at-a-time-edit-step) | stays on the chosen step |
| **Possible crash on the last page of a long pattern** | With `length` 128 on `edit page` 7, editing reads past the end of the pattern | fixed |

Installing the custom build is described in [CUSTOM.md](CUSTOM.md#installing-this-build-macos) (`scripts/install_custom_mac.sh`). It installs as **BespokeSynth Custom** next to the official app and shares its patches.

## Good to know

- **Snapshots** store the whole pattern, velocity squares included. If you rename the module, store its snapshots again: they remember the old control names.
- **`randomize`** rewrites every step:
  - `r density` is the share of steps with a note;
  - `r variety` is how many different pitches it uses;
  - `r accents` is the share of accents;
  - `r ties` is the share of ties. A tied note keeps its pitch on the next step half the time.
- The step controls show 16 steps at a time. For patterns longer than 16 steps, use `edit page`, or click the part of the note display that shows the other steps.
