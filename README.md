# CopyasCue
***plugin for MuseScore Studio 4.7+***

Copies the selected bars of one instrument into other parts as cue notes.
Small, silent, and without touching anything that is already in those bars.

**Installation:** put ***copy_as_cue.qml*** in _Documents/MuseScore4/Plugins_, then enable it under _Plugins_ → _Manage plugins_.

**Features**

* **Empty bars:** the cue goes on one side of the staff and the bar rest on the other, with the bar number at the rest. The count continues from the rests before it (e.g. 13-bar rest → 14, 15, 16…).
* **Bars with content:** slashes and notes stay as they are, and the cue goes above or below as rhythm only. You can choose real pitches instead. If existing notes would change, the plugin cancels the whole copy.
* **Clef:** the tickbox is on by default. Unticked, the cue is written at the correct pitch in the part's own clef.
* **Small and silent:** all cue notes were small and muted in the saved test files.
* **Undo:** one undo removes the whole cue.


**Limits**

* Percussion staves get rhythm only, because pitches can't be shown properly there.
Grace notes, slurs and dynamics are not copied.
* Bars with a % repeat sign are skipped, because writing into them would delete the sign. The dialog tells you which bars.
* The bar numbers are technically lyrics, the only text MuseScore would keep attached to a rest. They would show up if you export the lyrics.
* "Parts only" needs the parts to have been opened once. If a cue clef was added, the full score can show an extra clef after the cue, because MuseScore always shares clefs between score and parts.

![Alt](cue_example.png)

***Created and Tested using Claude Opus 5.6***