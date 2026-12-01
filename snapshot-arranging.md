# Arranging patterns with snapshots

How to turn a few sequencer patterns into a song: store each pattern in a `snapshots` module, then let a second sequencer switch between them at the right moments. Everything here works in the official Bespoke Synth as well as in the custom build. Line numbers refer to BespokeSynth's `Source/` files.

## The idea

```
dotsequencer (the arrangement) ──notes──▶ snapshots ──cable──▶ notesequencer / basslinesequencer / drumsequencer
```

- A `snapshots` module remembers the state of the modules it's cabled to, in numbered slots.
- **When it receives a note, it recalls the slot whose number is the note's pitch** (`Snapshots.cpp:407`). Pitch 0 recalls slot 0, pitch 3 recalls slot 3, and so on. A pitch with no slot is ignored.
- So any sequencer can drive it. A `dotsequencer` is the easiest to read: one row per slot, one column per step of time. A dot in row 2 at column 5 means "switch to pattern 2 here".

## Step 1: store the patterns

1. Create a `snapshots` module.
2. **Cable it to the whole module**, not to its controls. The snapshots module has two cable sources at its top left:
   - the left one is the module cable: drag it onto the sequencer's title bar. The snapshot then stores every control of that module, including controls that are hidden at the moment (an oscillator's envelope sliders when the envelope view is closed) and the pattern itself (a sequencer's steps, a bass line's velocities).
   - the right one connects single controls. Avoid it for patterns: you would have to cable every control, and hidden controls can't take a cable at all.
3. Make the first pattern in the sequencer, then **shift-click slot 1** in the snapshots grid to store it. Make the next pattern and shift-click slot 2, and so on. Use **add** if you need more slots.
4. **Keep slot 0 silent:** a pattern with no notes, stored with shift-click on slot 0. It's the "stop" pattern, and it gives you a clean state to come back to.
5. **Store every pattern with the sequencer switched on.** The snapshot also stores the `enabled` checkbox, so recalling a slot then starts its sequencer, even if something switched it off.

Clicking a slot (no modifier) recalls it, so you can try the patterns by hand before arranging them.

| In the snapshots grid | Does |
|---|---|
| click | recall that slot |
| shift + click | store into that slot |
| alt (option) + click | delete that slot |
| cmd + click | rename that slot |

The `store` and `delete` checkboxes at the top do the same as holding shift or alt, but they **stay on**: while `store` is checked, every slot you click, every slot picked in the `snapshot` dropdown and **every note that arrives** stores instead of recalling. Uncheck it as soon as you're done, or the arrangement will overwrite your patterns as it plays.

## Step 2: write the arrangement

1. Create a `dotsequencer` and set it up as a slot map:
   - `notemode`: **chromatic**, `octave`: **0**, `row offset`: 0. Row n then plays pitch n, so row n recalls slot n. Each row's label on the left shows its pitch in brackets, for example `(3)`.
   - `rows`: at least the number of slots.
   - `interval` × `cols` sets how long the arrangement is. For example, 8n × 16 columns is 2 bars, and 1n × 4 columns is 4 bars. Each column is one place where a switch can happen.
2. Cable the dotsequencer's note output into the snapshots module.
3. Click dots: a dot in row n at a column switches to pattern n at that step. The dot's length doesn't matter, only where it starts.
4. Leave row 0 empty if you want the arrangement to start from the patterns you've placed: slot 0 is the silent pattern.

The arrangement loops like any sequencer. To make it longer, use more columns or a longer interval. `double` doubles the number of columns and copies the dots into the new half.

## Step 3: set the arranger's priority (important)

Open the arranger's **triangle menu** and set **`transport_priority` to 0**.

On a step that both the arranger and the pattern sequencer play, Bespoke runs modules with the same priority **newest first** (`Transport.cpp:361`). If the pattern sequencer runs first, it plays its first step from the old pattern, then the switch happens: you hear the old pattern for one step after every change.

Measured on a real patch with a note logger:

| Arranger priority | Changes where the first step played the new pattern |
|---|---|
| 100 (default), arranger created first | 0 of 12 |
| 0 | 10 of 10, whatever the creation order |

The order without the priority depends on which module was created or loaded first, so a patch can work today and break after a reload. Lower runs first; the default is 100.

## Step 4: start and stop everything together

A `groupcontrol` switches several checkboxes at once. Cable its outputs to the `enabled` checkbox of each arranger and each pattern sequencer, then switch them all with its one checkbox.

`groupcontrol` adds a new output each time its last output gets a cable, and never removes the empty ones. After some rewiring it can have many useless outputs: delete it and make a new one with the same cables.

## Pitfalls

- **Renaming a module breaks the snapshots that hold it.** Snapshots store each control by its full path, such as `bassline~tone3` (`Snapshots.cpp:1267`). After a rename, recalling an old slot finds nothing to set. Store the patterns again after renaming.
- **`store` left on** overwrites slots, from your clicks and from the arranger's notes. See step 1.
- **Picking the slot that is already selected** in the `snapshot` dropdown does nothing: it doesn't count as a change. To store or recall it again, pick another slot first, or click the slot in the grid.
- **A pitch with no slot is ignored,** so a dot in a row above the last slot does nothing.
- **Snapshot changes apply at once,** even from the audio thread (`allow_set_on_audio_thread` is on by default). Combined with the priority setting, the switch lands exactly on the step.

## Example: a bass and drum arrangement

```
bass_arrange (dotsequencer, 8n × 16 = 2 bars, transport_priority 0)
    → bass_snapshots (slots 0-4: silent, then 4 bass patterns)
        → bassline (basslinesequencer)

drum_arrange (dotsequencer, 1n × 4 = 4 bars, transport_priority 0)
    → drum_snapshots (slots 0-2: silent, then 2 drum patterns)
        → drums~drumsequencer

groupcontrol → enabled of bass_arrange, bassline, drum_arrange, drums
```

The bass changes pattern every few steps within a 2-bar loop, while the drums change once a bar over 4 bars. Both arrangers loop independently, so their lengths can differ. Checked note by note over 23 bars: every change landed on its step.
