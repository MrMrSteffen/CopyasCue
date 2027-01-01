//==============================================================================
//  Copy as Cue  -  plugin for MuseScore Studio 4.7+
//
//  Copies the selected bars of one instrument into other parts as cue notes:
//  small, silent, and without touching anything that is already in those bars.
//
//  License: GPL-3.0-or-later
//==============================================================================

import QtQuick
import QtQuick.Layouts

import Muse.Ui
import Muse.UiComponents as MU

import MuseScore 3.0

MuseScore {
    id: root

    version: "1.0"
    title: "Copy as Cue"
    description: "Copies the selected bars into other parts as small, silent cue notes."
    categoryCode: "composing-arranging-tools"
    pluginType: "dialog"
    requiresScore: true

    width: 460
    height: 690

    // ---- dialog state -------------------------------------------------------

    property var    source: null          // filled by readSelection()
    property string problem: ""           // why the plugin cannot run
    property string warning: ""           // what the user should know before copying
    property var    chosen: ({})          // staffIdx -> true

    property int    optVoice: 0
    property bool   optAbove: true
    property bool   optRhythm: true       // bars with content: rhythm only (true) or real pitches
    property int    optOctave: 0
    property bool   optClef: true
    property bool   optCount: true
    property bool   optContinue: true
    property bool   optPartOnly: false

    readonly property real numberSize: 9          // bar numbers, in points

    onRun: {
        problem = readSelection();
    }

    //==========================================================================
    //  Reading the score
    //==========================================================================

    function isChord(e) { return e && e.type === Element.CHORD; }
    function isRest(e)  { return e && e.type === Element.REST; }
    function minOf(a, b) { return a < b ? a : b; }

    // All chords/rests of one track inside one bar: [{ tick, fraction, el }]
    function crList(measure, track) {
        var out = [];
        for (var s = measure.firstSegment; s; s = s.nextInMeasure) {
            if (s.segmentType !== Segment.ChordRest)
                continue;
            var e = s.elementAt(track);
            if (e)
                out.push({ tick: s.tick, fraction: s.fraction, el: e });
        }
        return out;
    }

    // Cue notes are recognised by being small and silent.
    function isCueChord(ch) {
        if (!ch.small)
            return false;
        for (var i = 0; i < ch.notes.length; ++i)
            if (ch.notes[i].play)
                return false;
        return true;
    }

    // What does a staff contain in one bar?
    //   resting: the player has nothing to play (existing cues do not count)
    //   pristine: only voice 1 is in use, and it holds nothing but rests
    function barInfo(measure, staffIdx) {
        var info = { resting: true, pristine: true, voices: [], hasCue: false, repeat: false };
        for (var v = 0; v < 4; ++v) {
            var list = crList(measure, staffIdx * 4 + v);
            info.voices.push(list);
            if (v > 0 && list.length)
                info.pristine = false;
            for (var i = 0; i < list.length; ++i) {
                var e = list[i].el;
                if (isRest(e))
                    continue;
                info.pristine = false;
                if (!isChord(e))
                    info.repeat = true;
                if (isChord(e) && isCueChord(e))
                    info.hasCue = true;
                else
                    info.resting = false;
            }
        }
        // Inside a two- or four-bar repeat, the bars without the sign are blank
        if (!info.voices[0].length) {
            info.resting = info.pristine = false;
            info.repeat = true;
        }
        return info;
    }

    // Fingerprint of the notes a player already has in a bar
    function fingerprint(info, measure, staffIdx) {
        var out = [];
        for (var v = 0; v < 4; ++v) {
            if (!info.voices[v].length)
                continue;
            var list = crList(measure, staffIdx * 4 + v);
            for (var i = 0; i < list.length; ++i) {
                var e = list[i].el;
                var n = isChord(e) ? Array.from(e.notes).map(function(x) { return x.pitch; }) : [];
                out.push([v, list[i].tick, e.name, n.join("+")].join(":"));
            }
        }
        return out.join(" ");
    }

    function measureAt(tick) {
        var m = curScore.firstMeasure;
        while (m && m.tick.ticks + m.ticks.ticks <= tick)
            m = m.nextMeasure;
        return m;
    }

    // The clef in force at a tick, for concert and transposed notation.
    function clefAt(staffIdx, tick) {
        var found = null;
        for (var s = curScore.firstMeasure.firstSegment; s && s.tick <= tick; s = s.next) {
            if (s.segmentType !== Segment.Clef && s.segmentType !== Segment.HeaderClef)
                continue;
            var c = s.elementAt(staffIdx * 4);
            if (c && c.type === Element.CLEF)
                found = { concert: c.concertClefType, transposing: c.transposingClefType };
        }
        return found;
    }

    function staffLabel(idx) {
        var staff = curScore.staves[idx];
        var part = staff.part;
        var name = part.longName || part.partName || part.shortName || ("Staff " + (idx + 1));
        name = plain(name);
        var n = (part.endTrack - part.startTrack) / 4;
        if (n > 1)
            name += " (staff " + (idx - part.startTrack / 4 + 1) + ")";
        return name;
    }

    function plain(t) { return String(t).replace(/<[^>]*>/g, "").replace(/\s+/g, " ").trim(); }

    function escapeXml(t) {
        return t.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
    }

    // Reads the selection. Returns "" or a message for the user.
    function readSelection() {
        source = null;
        if (!curScore)
            return "Open a score first.";
        if (curScore.parts.length && !curScore.parts[0].is(curScore.parts[0].masterPart))
            return "This is a part. Open the full score, select the bars there and start the plugin again.";
        var sel = curScore.selection;
        if (!sel || !sel.isRange)
            return "Select the bars you want to copy (click the first bar, Shift+click the last), then start the plugin again.";
        if (sel.endStaff - sel.startStaff !== 1)
            return "Select bars on one staff only: the staff the cue is taken from.";

        var staffIdx = sel.startStaff;
        var start = sel.startSegment.tick;
        var lastM = curScore.lastMeasure;
        var end = sel.endSegment ? sel.endSegment.tick : lastM.tick.ticks + lastM.ticks.ticks;

        var bars = [];
        for (var m = measureAt(start); m && m.tick.ticks < end; m = m.nextMeasure)
            bars.push(m);

        var voices = [];
        for (var v = 0; v < 4; ++v)
            if (cueEvents(bars, staffIdx, v, start, end).some(function(ev) { return isChord(ev.el); }))
                voices.push(v);
        if (!voices.length)
            return "The selected bars contain no notes.";

        optVoice = voices[0];
        var part = curScore.staves[staffIdx].part;
        source = {
            staffIdx: staffIdx, start: start, end: end, voices: voices, count: bars.length,
            label: staffLabel(staffIdx),
            shortName: plain(part.shortName || part.longName || part.partName)
        };
        labelField.currentText = source.shortName;

        var list = [];
        for (var i = 0; i < curScore.nstaves; ++i) {
            if (i === staffIdx || curScore.staves[i].isTabStaff(bars[0].tick))
                continue;
            list.push({ idx: i, name: staffLabel(i) });
        }
        targetList.model = list;
        return list.length ? "" : "There is no other staff to paste the cue into.";
    }

    // Chords and rests of the source voice that belong to the selection.
    // A tuplet that is only partly selected is taken as a whole.
    function cueEvents(bars, staffIdx, voice, start, end) {
        var out = [];
        for (var b = 0; b < bars.length; ++b) {
            var list = crList(bars[b], staffIdx * 4 + voice);
            for (var i = 0; i < list.length; ++i) {
                var ev = list[i];
                if (!isChord(ev.el) && !isRest(ev.el))
                    continue;
                ev.bar = b;
                ev.inside = ev.tick >= start && ev.tick < end;
                out.push(ev);
            }
        }
        for (var k = 0; k < out.length; ++k) {
            var top = out[k].el.topTuplet;
            if (!out[k].inside && top)
                out[k].inside = out.some(function(o) {
                    return o.inside && o.el.topTuplet && o.el.topTuplet.is(top);
                });
        }
        return out.filter(function(o) { return o.inside; });
    }

    //==========================================================================
    //  Bar counting
    //==========================================================================

    // Does a multi-bar rest end before this bar, so that a new count begins here?
    function countBreaksBefore(measure) {
        var prev = measure.prevMeasure;
        if (!prev)
            return true;
        if (measure.repeatStart || prev.repeatEnd)
            return true;
        for (var s = measure.firstSegment; s; s = s.nextInMeasure) {
            if (s.tick !== measure.tick.ticks)
                break;
            if (s.segmentType === Segment.TimeSig)
                return true;
            for (var i = 0; i < s.annotations.length; ++i) {
                var t = s.annotations[i].type;
                if (t === Element.REHEARSAL_MARK || t === Element.TEMPO_TEXT)
                    return true;
            }
        }
        for (var p = prev.lastSegment; p; p = p.prevInMeasure) {
            if (p.segmentType !== Segment.EndBarLine)
                continue;
            for (var trk = 0; trk < curScore.ntracks; trk += 4) {
                var bl = p.elementAt(trk);
                if (bl && bl.type === Element.BAR_LINE)
                    return bl.barlineType === BarLineType.DOUBLE || bl.barlineType === BarLineType.END;
            }
        }
        return false;
    }

    // Number of bars the player has already been resting when `measure` begins.
    function restsBefore(measure, staffIdx) {
        var n = 0;
        while (!countBreaksBefore(measure)) {
            measure = measure.prevMeasure;
            if (!barInfo(measure, staffIdx).resting)
                break;
            ++n;
        }
        return n;
    }

    //==========================================================================
    //  Writing
    //==========================================================================

    // Everything both the check and the copy need to know
    function job() {
        var j = { targets: [], bars: [] };
        for (var key in chosen)
            if (chosen[key])
                j.targets.push(parseInt(key));
        j.targets.sort(function(a, b) { return a - b; });
        for (var m = measureAt(source.start); m && m.tick.ticks < source.end; m = m.nextMeasure)
            j.bars.push(m);
        j.src = {
            staff: curScore.staves[source.staffIdx],
            staffIdx: source.staffIdx,
            events: cueEvents(j.bars, source.staffIdx, optVoice, source.start, source.end),
            clef: clefAt(source.staffIdx, source.start)
        };
        return j;
    }

    // What will not be copied, or not as asked? Returns "" if there is nothing to say.
    function check() {
        var j = job();
        var full = [], noPart = [], notes = [];
        for (var i = 0; i < j.targets.length; ++i) {
            var plan = makePlan(j.src, j.targets[i], j.bars);
            for (var b = 0; b < plan.length; ++b)
                if (plan[b].hasNotes && plan[b].voice < 0)
                    full.push(staffLabel(j.targets[i]) + ", bar " + (plan[b].measure.no + 1));
            if (optPartOnly && !partViews(j.targets[i]).length)
                noPart.push(staffLabel(j.targets[i]));
        }
        if (full.length)
            notes.push("These bars have a repeat sign or no free voice and will be skipped: " + full.join("; ") + ".");
        if (j.src.events.some(function(ev) { return isChord(ev.el) && ev.el.graceNotes.length; }))
            notes.push("Grace notes will be left out.");
        if (noPart.length)
            notes.push("The cue will stay visible in the score for " + noPart.join(", ")
                       + ", because that part has not been opened yet. To avoid this, open the part first (Parts button).");
        return notes.join("\n\n");
    }

    // Copies the cue. Returns "" or an error message.
    function apply() {
        var j = job();
        var label = labelField.currentText.trim();
        var done = [];

        curScore.startCmd("Copy as cue");
        try {
            for (var i = 0; i < j.targets.length; ++i)
                done.push(writeCue(j.src, j.targets[i], j.bars, label));
        } catch (err) {
            curScore.endCmd(true);          // leave the score exactly as it was
            console.log("Copy as Cue: " + err + "\n" + err.stack);
            return "Something went wrong and nothing was changed.\n\n" + err;
        }

        // MuseScore only accepts the "tie" command while no dialog is open, so
        // the dialog is closed before the ties are added. It is still one undo step.
        quit();
        try {
            for (i = 0; i < done.length; ++i)
                finishCue(done[i], j.targets[i], label);
            curScore.endCmd();
        } catch (err2) {
            curScore.endCmd(true);
            console.log("Copy as Cue: " + err2 + "\n" + err2.stack);
        }
        curScore.selection.selectRange(source.start, source.end, source.staffIdx, source.staffIdx + 1);
        return "";
    }

    // Decides how each bar is treated. Changes nothing.
    function makePlan(src, staffIdx, bars) {
        var staff = curScore.staves[staffIdx];
        var first = bars[0].tick;
        var drums = staff.isDrumStaff(first);
        var bothDrums = drums && src.staff.isDrumStaff(first);
        var unpitched = drums || src.staff.isDrumStaff(first);
        var plan = [];
        var count = optContinue ? restsBefore(bars[0], staffIdx) : 0;
        for (var b = 0; b < bars.length; ++b) {
            var info = barInfo(bars[b], staffIdx);
            var p = { measure: bars[b], info: info, events: [], number: 0 };
            for (var i = 0; i < src.events.length; ++i)
                if (src.events[i].bar === b)
                    p.events.push(src.events[i]);
            p.hasNotes = p.events.some(function(ev) { return isChord(ev.el); });

            count = info.resting ? count + 1 : 0;
            if (optCount && info.resting && !info.hasCue)
                p.number = count;

            // Melody only where it can be read: rhythm on percussion staves,
            // and (by default) wherever the player has something of their own.
            p.rhythm = bothDrums ? !info.resting && optRhythm
                                 : unpitched || (!info.resting && optRhythm);
            p.before = info.pristine ? "" : fingerprint(info, bars[b], staffIdx);
            if (info.pristine)
                p.voice = optAbove ? 0 : 1;
            else
                p.voice = freeVoice(info);
            plan.push(p);
        }
        return plan;
    }

    function writeCue(src, staffIdx, bars, label) {
        var staff = curScore.staves[staffIdx];
        var first = bars[0].tick;
        var unpitched = staff.isDrumStaff(first) || src.staff.isDrumStaff(first);
        var plan = makePlan(src, staffIdx, bars);
        var b, p;

        // --- clefs, only around bars that are otherwise empty -------------------
        var clefTicks = [];                  // where a cue clef was added
        if (optClef && !unpitched)
            writeClefs(src, staffIdx, plan, clefTicks);

        // --- notes --------------------------------------------------------------
        var tr = transposition(src, staff, first);
        var written = [];                    // [{ from: source note, to: new note }]
        var rests = [];                      // rests to be moved outside the staff
        for (b = 0; b < plan.length; ++b) {
            p = plan[b];
            if (p.hasNotes && p.voice >= 0) {
                if (p.info.pristine && optAbove)
                    moveRestsToVoice2(p, staffIdx);
                writeBar(p, staff, staffIdx, tr, written, rests);
            }
        }
        placeRests(rests, bars);

        // Safety net: whatever was in the bars must still be there
        for (b = 0; b < plan.length; ++b)
            if (plan[b].before !== "" && fingerprint(plan[b].info, plan[b].measure, staffIdx) !== plan[b].before)
                throw new Error("existing notes would have changed in " + staffLabel(staffIdx)
                                + ", bar " + (plan[b].measure.no + 1));

        // --- bar numbers and the name of the cued instrument --------------------
        for (b = 0; b < plan.length; ++b)
            if (plan[b].number)
                writeNumber(plan[b], staffIdx);
        if (label && written.length)
            writeLabel(label, staffIdx, plan);

        return { plan: plan, written: written, clefTicks: clefTicks };
    }

    // The steps that need the ties
    function finishCue(cue, staffIdx, label) {
        writeTies(cue.written);
        if (optPartOnly)
            showInPartOnly(staffIdx, cue.plan, label, cue.clefTicks);
    }

    // First voice without any content; voices 1/3 have stems up, 2/4 stems down.
    function freeVoice(info) {
        if (info.repeat)                     // writing here would delete the repeat sign
            return -1;
        var order = optAbove ? [2, 3, 1] : [1, 3, 2];
        for (var i = 0; i < order.length; ++i)
            if (!info.voices[order[i]].length)
                return order[i];
        return -1;
    }

    function cursorAt(staffIdx, voice, fraction) {
        var c = curScore.newCursor();
        c.track = staffIdx * 4 + voice;
        c.rewindToFraction(fraction);
        return c;
    }

    // Cue above: the cue takes voice 1, the player's own rest moves to voice 2.
    function moveRestsToVoice2(p, staffIdx) {
        var rests = p.info.voices[0];
        p.movedRestY = rests[0].el.posY;
        for (var i = 0; i < rests.length; ++i) {
            var copy = rests[i].el.clone();
            cursorAt(staffIdx, 1, rests[i].fraction).add(copy);
        }
    }

    // How source spelling becomes target spelling. Tonal pitch classes count
    // fifths, so a transposition is a constant distance on that line.
    function transposition(src, staff, tick) {
        var iv = staff.transpose(tick);
        var fifths = -(iv.chromatic * 7 - iv.diatonic * 12);
        var sv = src.staff.transpose(tick);
        var srcConcertKey = src.staff.key(tick) + (sv.chromatic * 7 - sv.diatonic * 12);
        // Written keys with many accidentals may be respelled (e.g. 8 sharps -> 4 flats)
        var keyDiff = staff.key(tick) - srcConcertKey;
        if (keyDiff - fifths === 12 || keyDiff - fifths === -12)
            fifths = keyDiff;
        // A pitch that never needs an accidental, for rhythm-only cues
        var tonic = (((staff.key(tick) * 7) % 12) + 12) % 12;
        return { fifths: fifths, neutralPitch: 60 + tonic + iv.chromatic };
    }

    function clampTpc(t) {
        while (t > 26) t -= 12;
        while (t < 6)  t += 12;
        return t;
    }

    function rhythmPitch(staff, p, tr) {
        if (!staff.isDrumStaff(p.measure.tick))
            return tr.neutralPitch;
        var ds = staff.part.instrumentAtTick(p.measure.tick.ticks).drumset;
        var prefer = [38, 40, 37, 76, 77];
        for (var i = 0; i < prefer.length; ++i)
            if (ds.isValid(prefer[i]))
                return prefer[i];
        for (var n = 0; n < 128; ++n)
            if (ds.isValid(n))
                return n;
        return 38;
    }

    // Adding a second voice would flip the stems of the notes already there,
    // so chords without a fixed stem direction keep the one they have now.
    function keepStems(p) {
        for (var v = 0; v < 4; ++v) {
            for (var i = 0; i < p.info.voices[v].length; ++i) {
                var e = p.info.voices[v][i].el;
                if (!isChord(e) || e.noStem || e.stemDirection != Direction.AUTO)
                    continue;
                var dir = e.up ? Direction.UP : Direction.DOWN;
                if (e.beam)
                    e.beam.stemDirection = dir;
                e.stemDirection = dir;
            }
        }
    }

    // Staff line for rhythm-only cues: outside the staff and clear of the
    // player's own notes and stems. (0 = top line, 1 = space below it, ...)
    function rhythmLine(staff, p) {
        var line = optAbove ? -1 : staff.bottomLine(p.measure.tick) + 1;
        for (var v = 0; v < 4; ++v) {
            for (var i = 0; i < p.info.voices[v].length; ++i) {
                var e = p.info.voices[v][i].el;
                if (!isChord(e))
                    continue;
                for (var n = 0; n < e.notes.length; ++n) {
                    var note = e.notes[n];
                    var l = note.fixed ? note.fixedLine : note.line;
                    line = optAbove ? Math.min(line, l - 3) : Math.max(line, l + 3);
                    if (e.stem && e.up === optAbove)
                        line = optAbove ? Math.min(line, l - 8) : Math.max(line, l + 8);
                }
            }
        }
        return line;
    }

    // On percussion staves MuseScore puts every new note into the voice that the
    // drumset assigns to its pitch, and would overwrite what is there. So the
    // drumset is pointed at the cue voice while a bar is written.
    function setDrumVoice(part, measure, voice) {
        var ds = part.instrumentAtTick(measure.tick.ticks).cloneDrumset();
        for (var n = 0; n < 128; ++n)
            if (ds.isValid(n))
                ds.setVoice(n, voice);
        curScore.replaceDrumset(part, measure.tick, ds);
    }

    // Does the player have a note right where the cue would normally go?
    function nearEdge(p, edge) {
        for (var v = 0; v < 4; ++v)
            for (var i = 0; i < p.info.voices[v].length; ++i) {
                var e = p.info.voices[v][i].el;
                for (var n = 0; isChord(e) && n < e.notes.length; ++n) {
                    var l = e.notes[n].fixed ? e.notes[n].fixedLine : e.notes[n].line;
                    if (optAbove ? l <= edge + 1 : l >= edge - 1)
                        return true;
                }
            }
        return false;
    }

    function writeBar(p, staff, staffIdx, tr, written, rests) {
        var dir = optAbove ? Direction.UP : Direction.DOWN;
        var edge = optAbove ? -1 : staff.bottomLine(p.measure.tick) + 1;
        var line = p.rhythm ? rhythmLine(staff, p) : 0;
        if (nearEdge(p, edge))
            edge = line;                     // side by side, the notes would be pushed apart
        if (!p.info.pristine)
            keepStems(p);
        var openTuplets = [];
        var instrument = staff.part.instrumentAtTick(p.measure.tick.ticks);
        var ownDrumset = instrument.cloneDrumset();
        if (ownDrumset)
            setDrumVoice(staff.part, p.measure, p.voice);

        for (var i = 0; i < p.events.length; ++i) {
            var ev = p.events[i];

            // Open the tuplets that start here, outermost first
            var chain = [];
            for (var t = ev.el.tuplet; t; t = t.tuplet)
                chain.unshift(t);
            for (var k = 0; k < chain.length; ++k) {
                if (openTuplets.some(function(o) { return o.is(chain[k]); }))
                    continue;
                openTuplets.push(chain[k]);
                cursorAt(staffIdx, p.voice, ev.fraction)
                    .addTuplet(fraction(chain[k].actualNotes, chain[k].normalNotes), chain[k].duration);
            }

            var c = cursorAt(staffIdx, p.voice, ev.fraction);
            var d = ev.el.duration;
            c.setDuration(d.numerator, d.denominator);

            if (isRest(ev.el)) {
                c.addRest();
                continue;
            }

            var from = [];
            for (k = 0; k < ev.el.notes.length; ++k)
                from.push(ev.el.notes[k]);
            if (p.rhythm) {
                c.addNote(rhythmPitch(staff, p, tr), false);
            } else {
                if (ownDrumset)
                    from = from.filter(function(n) { return ownDrumset.isValid(n.pitch); });
                for (k = 0; k < from.length; ++k)
                    c.addNote(from[k].pitch + (ownDrumset ? 0 : 12 * optOctave), k > 0);
                if (!from.length)
                    c.addNote(rhythmPitch(staff, p, tr), false);
            }

            var chord = cursorAt(staffIdx, p.voice, ev.fraction).element;
            if (!isChord(chord))
                throw new Error("could not write a note in " + staffLabel(staffIdx)
                                + ", bar " + (p.measure.no + 1));
            chord.stemDirection = dir;
            if (p.rhythm && line !== edge)
                chord.offsetY = (line - edge) / 2;    // an offset, to avoid ledger lines
            chord.beamMode = ev.el.beamMode;
            for (k = 0; k < chord.notes.length; ++k) {
                var note = chord.notes[k];
                note.play = false;
                if (p.rhythm) {
                    note.headGroup = NoteHeadGroup.HEAD_NORMAL;
                    note.fixed = true;
                    note.fixedLine = edge;
                } else {
                    var twin = from.filter(function(n) { return n.pitch + (ownDrumset ? 0 : 12 * optOctave) === note.pitch; })[0];
                    if (!twin)
                        continue;
                    if (!staff.isDrumStaff(ev.fraction)) {
                        note.tpc1 = twin.tpc1;
                        note.tpc2 = clampTpc(twin.tpc1 + tr.fifths);
                    }
                    if (twin.headGroup !== NoteHeadGroup.HEAD_NORMAL)
                        note.headGroup = twin.headGroup;
                    written.push({ from: twin, to: note });
                }
            }
            if (p.rhythm)
                written.push({ from: from[0], to: chord.notes[0] });

            // Added through a cursor: a clone still carries the track of its
            // source, and only the cursor moves it to the target staff.
            var arts = [];
            for (k = 0; k < ev.el.articulations.length; ++k)
                if (ev.el.articulations[k].type === Element.ARTICULATION)
                    arts.push(ev.el.articulations[k].clone());
            for (k = 0; k < arts.length; ++k)
                cursorAt(staffIdx, p.voice, ev.fraction).add(arts[k]);
        }

        if (ownDrumset)
            curScore.replaceDrumset(staff.part, p.measure.tick, ownDrumset);

        // Everything in the cue voice is small, including rests MuseScore filled in
        var all = crList(p.measure, staffIdx * 4 + p.voice);
        for (i = 0; i < all.length; ++i) {
            all[i].el.small = true;
            if (p.rhythm && isRest(all[i].el)) {
                all[i].el.autoplace = false;
                rests.push({ el: all[i].el, y: line / 2 - 0.5 });
            }
        }
    }

    // Rests of a rhythm-only cue belong next to its notes, outside the staff.
    function placeRests(rests, bars) {
        if (!rests.length)
            return;
        var last = bars[bars.length - 1];
        curScore.doLayout(bars[0].tick, fractionFromTicks(last.tick.ticks + last.ticks.ticks));
        for (var i = 0; i < rests.length; ++i)
            rests[i].el.offsetY = rests[i].y - rests[i].el.posY;
    }

    function writeTies(written) {
        for (var i = 0; i < written.length; ++i) {
            var tie = written[i].from.tieForward;
            if (!tie || written[i].to.tieForward)
                continue;
            var target = tie.endNote;
            var ok = target && written.some(function(w) { return w.from.is(target); });
            if (!ok)
                continue;
            curScore.selection.select(written[i].to, false);
            cmd("tie");
        }
        curScore.selection.clear();
    }

    // One clef where a stretch of otherwise empty cue bars begins, and the
    // part's own clef again where it ends.
    function writeClefs(src, staffIdx, plan, clefTicks) {
        var own = clefAt(staffIdx, plan[0].measure.tick.ticks);
        if (!own || !src.clef)
            return;
        var shown = curScore.staves[staffIdx].clefType(plan[0].measure.tick);
        if (src.clef.concert === shown)
            return;

        for (var b = 0; b < plan.length; ++b) {
            if (!plan[b].info.pristine || !plan[b].hasNotes)
                continue;
            var e = b;                        // last bar with notes in this stretch
            for (var k = b; k < plan.length && plan[k].info.pristine; ++k)
                if (plan[k].hasNotes)
                    e = k;
            addClef(staffIdx, plan[b].measure.tick, src.clef.concert, src.clef.concert);
            clefTicks.push(plan[b].measure.tick.ticks);
            var next = plan[e].measure.nextMeasure;
            if (next)
                addClef(staffIdx, next.tick, own.concert, own.transposing);
            b = k - 1;
        }
    }

    function addClef(staffIdx, fraction, concert, transposing) {
        var clef = newElement(Element.CLEF);
        clef.concertClefType = concert;
        clef.transposingClefType = transposing;
        cursorAt(staffIdx, 0, fraction).add(clef);
    }

    // The bar number is attached to the bar rest itself, so it stays centred
    // below (or above) the rest however the music is spaced. The only text
    // MuseScore can attach to a rest is a lyrics syllable, so that is its type.
    function writeNumber(p, staffIdx) {
        var restVoice = p.info.pristine && p.hasNotes && optAbove ? 1 : 0;
        var list = crList(p.measure, staffIdx * 4 + restVoice);
        if (!list.length || !isRest(list[0].el))
            return;
        var t = newElement(Element.LYRICS);
        t.text = String(p.number);
        t.fontStyle = 1;                     // bold, like multi-bar rest numbers
        t.fontSize = numberSize;
        t.placement = optAbove ? Placement.BELOW : Placement.ABOVE;
        cursorAt(staffIdx, restVoice, list[0].fraction).add(t);
    }

    function writeLabel(label, staffIdx, plan) {
        for (var b = 0; b < plan.length; ++b) {
            if (!plan[b].hasNotes || plan[b].voice < 0)
                continue;
            var t = newElement(Element.STAFF_TEXT);
            t.text = escapeXml(label);
            cursorAt(staffIdx, 0, plan[b].measure.tick).add(t);
                return;
        }
    }

    //==========================================================================
    //  Parts only
    //==========================================================================

    // MuseScore keeps visibility independent between score and part when it is
    // changed in the part. So: hide in the score, then show again in the parts.
    function partViews(staffIdx) {
        var part = curScore.staves[staffIdx].part;
        var offset = staffIdx - part.startTrack / 4;
        var views = [];
        for (var i = 0; i < curScore.excerpts.length; ++i) {
            var ps = curScore.excerpts[i].partScore;
            for (var j = 0; j < ps.parts.length; ++j)
                if (ps.parts[j].masterPart.is(part))
                    views.push({ score: ps, staffIdx: ps.parts[j].startTrack / 4 + offset });
        }
        return views;
    }

    function showInPartOnly(staffIdx, plan, label, clefTicks) {
        var views = partViews(staffIdx);
        if (!views.length)
            return;
        setCueVisible(curScore, staffIdx, plan, label, clefTicks, false);
        for (var i = 0; i < views.length; ++i)
            setCueVisible(views[i].score, views[i].staffIdx, plan, label, clefTicks, true);
    }

    function setCueVisible(score, staffIdx, plan, label, clefTicks, on) {
        // Stems, flags and beams only exist once the music has been laid out
        var last = plan[plan.length - 1].measure;
        var from = plan[0].measure.tick;
        var to = last.tick.ticks + last.ticks.ticks;
        score.doLayout(from, fractionFromTicks(to));

        var show = function(e) { if (e) e.visible = on; };
        var ownRests = [];
        var labelDone = false;
        for (var s = score.firstMeasure.firstSegment; s && s.tick <= to; s = s.next) {
            if (s.segmentType === Segment.Clef || s.segmentType === Segment.HeaderClef) {
                // Clefs are always shared between score and part. Only the clef that
                // opens the cue is hidden in the score; the one that restores the
                // part's own clef and those at the start of a system must stay, or
                // the notes after the cue could be misread.
                if (s.segmentType === Segment.Clef && clefTicks.indexOf(s.tick) >= 0)
                    show(s.elementAt(staffIdx * 4));
                continue;
            }
            if (s.segmentType !== Segment.ChordRest || s.tick < from.ticks)
                continue;
            var p = plan.filter(function(q) {
                return s.tick >= q.measure.tick.ticks && s.tick < q.measure.tick.ticks + q.measure.ticks.ticks;
            })[0];
            if (!p)
                continue;
            if (p.number) {
                for (var v = 0; v < 2; ++v) {
                    var r = s.elementAt(staffIdx * 4 + v);
                    for (var l = 0; isRest(r) && l < r.lyrics.length; ++l)
                        show(r.lyrics[l]);
                }
            }
            if (!p.hasNotes || p.voice < 0)
                continue;
            for (var a = 0; label && !labelDone && a < s.annotations.length; ++a) {
                var t = s.annotations[a];
                if (t.type === Element.STAFF_TEXT && t.staffIdx === staffIdx && plain(t.text) === plain(escapeXml(label))) {
                    show(t);
                    labelDone = true;
                }
            }
            showChordRest(s.elementAt(staffIdx * 4 + p.voice), show);
            if (p.movedRestY !== undefined && isRest(s.elementAt(staffIdx * 4 + 1)))
                ownRests.push({ el: s.elementAt(staffIdx * 4 + 1), y: p.movedRestY });
        }

        // With the cue hidden, the player's own rests go back to the middle
        for (var i = 0; !on && i < ownRests.length; ++i)
            ownRests[i].el.autoplace = false;
        if (!on)
            score.doLayout(from, fractionFromTicks(to));
        for (i = 0; i < ownRests.length; ++i) {
            ownRests[i].el.offsetY = on ? 0 : ownRests[i].y - ownRests[i].el.posY;
            if (on)
                ownRests[i].el.autoplace = true;
        }
    }

    function showChordRest(e, show) {
        if (!e)
            return;
        show(e.beam);
        for (var t = e.tuplet; t; t = t.tuplet)
            show(t);
        if (isRest(e)) {
            show(e);
            return;
        }
        show(e.stem);
        show(e.hook);
        for (var a = 0; a < e.articulations.length; ++a)
            show(e.articulations[a]);
        for (var n = 0; n < e.notes.length; ++n) {
            var note = e.notes[n];
            show(note);
            show(note.accidental);
            show(note.tieForward);
            for (var d = 0; d < note.dots.length; ++d)
                show(note.dots[d]);
        }
    }


    // ==========================================================================
    //  Dialog
    // ==========================================================================

    function anyChosen() {
        for (var k in chosen)
            if (chosen[k])
                return true;
        return false;
    }

    function choose(idx, on) {
        var c = Object.assign({}, chosen);
        c[idx] = on;
        chosen = c;
    }

    component Caption: MU.StyledTextLabel {
        horizontalAlignment: Text.AlignLeft
        Layout.preferredWidth: 150
    }

    // Shown when the plugin cannot run, or when there is something to report
    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 20
        visible: root.problem !== ""
        MU.StyledTextLabel {
            Layout.fillWidth: true
            Layout.fillHeight: true
            wrapMode: Text.WordWrap
            horizontalAlignment: Text.AlignLeft
            verticalAlignment: Text.AlignTop
            maximumLineCount: 12
            text: root.problem
        }
        MU.FlatButton {
            Layout.alignment: Qt.AlignRight
            text: "OK"
            accentButton: true
            onClicked: quit()
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 20
        visible: root.problem === "" && root.warning !== ""
        MU.StyledTextLabel {
            Layout.fillWidth: true
            Layout.fillHeight: true
            wrapMode: Text.WordWrap
            horizontalAlignment: Text.AlignLeft
            verticalAlignment: Text.AlignTop
            maximumLineCount: 24
            text: root.warning
        }
        RowLayout {
            Layout.fillWidth: true
            Item { Layout.fillWidth: true }
            MU.FlatButton {
                text: "Back"
                onClicked: root.warning = ""
            }
            MU.FlatButton {
                text: "Copy anyway"
                accentButton: true
                onClicked: root.problem = root.apply()
            }
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 20
        spacing: 12
        visible: root.problem === "" && root.warning === ""

        MU.StyledTextLabel {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignLeft
            text: root.source ? "Cue from " + root.source.label + ", " + root.source.count
                                + (root.source.count === 1 ? " bar" : " bars") : ""
        }

        RowLayout {
            Layout.fillWidth: true
            MU.StyledTextLabel {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignLeft
                font: ui.theme.bodyBoldFont
                text: "Paste into"
            }
            MU.FlatButton {
                text: "All"
                onClicked: {
                    var c = {};
                    for (var i = 0; i < targetList.model.length; ++i)
                        c[targetList.model[i].idx] = true;
                    root.chosen = c;
                }
            }
            MU.FlatButton {
                text: "None"
                onClicked: root.chosen = ({})
            }
        }

        MU.StyledListView {
            id: targetList
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 8
            model: []
            delegate: MU.CheckBox {
                width: targetList.width - 16
                text: modelData.name
                checked: root.chosen[modelData.idx] === true
                onClicked: root.choose(modelData.idx, !checked)
            }
        }

        MU.SeparatorLine { Layout.fillWidth: true }

        GridLayout {
            Layout.fillWidth: true
            columns: 2
            columnSpacing: 12
            rowSpacing: 8

            Caption { text: "Name above the cue" }
            MU.TextInputField {
                id: labelField
                Layout.fillWidth: true
                onTextChanged: function(value) { currentText = value; }
            }

            Caption { text: "Source voice"; visible: voiceBox.visible }
            MU.StyledDropdown {
                id: voiceBox
                Layout.fillWidth: true
                visible: root.source !== null && root.source.voices.length > 1
                model: root.source ? root.source.voices.map(function(v) { return { text: "Voice " + (v + 1), value: v }; }) : []
                currentIndex: indexOfValue(root.optVoice)
                onActivated: function(index, value) { root.optVoice = value; }
            }

            Caption { text: "Cue position" }
            MU.StyledDropdown {
                Layout.fillWidth: true
                model: [{ text: "Above", value: true }, { text: "Below", value: false }]
                currentIndex: root.optAbove ? 0 : 1
                onActivated: function(index, value) { root.optAbove = value; }
            }

            Caption { text: "Bars with music in them" }
            MU.StyledDropdown {
                Layout.fillWidth: true
                model: [{ text: "Rhythm outside the staff", value: true },
                        { text: "Real pitches", value: false }]
                currentIndex: root.optRhythm ? 0 : 1
                onActivated: function(index, value) { root.optRhythm = value; }
            }

            Caption { text: "Octave" }
            MU.StyledDropdown {
                Layout.fillWidth: true
                model: [{ text: "Two octaves up", value: 2 }, { text: "One octave up", value: 1 },
                        { text: "As it sounds", value: 0 },
                        { text: "One octave down", value: -1 }, { text: "Two octaves down", value: -2 }]
                currentIndex: 2 - root.optOctave
                onActivated: function(index, value) { root.optOctave = value; }
            }
        }

        MU.CheckBox {
            Layout.fillWidth: true
            text: "Add the clef if the cue uses a different one"
            checked: root.optClef
            onClicked: root.optClef = !checked
        }
        MU.CheckBox {
            Layout.fillWidth: true
            text: "Number the empty bars"
            checked: root.optCount
            onClicked: root.optCount = !checked
        }
        MU.CheckBox {
            Layout.fillWidth: true
            Layout.leftMargin: 28
            enabled: root.optCount
            text: "Continue from the rests before the cue"
            checked: root.optContinue
            onClicked: root.optContinue = !checked
        }
        MU.CheckBox {
            Layout.fillWidth: true
            text: "Show in the parts only, hide in the full score"
            checked: root.optPartOnly
            onClicked: root.optPartOnly = !checked
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 4
            Item { Layout.fillWidth: true }
            MU.FlatButton {
                text: "Cancel"
                onClicked: quit()
            }
            MU.FlatButton {
                text: "Copy as cue"
                accentButton: true
                enabled: root.anyChosen()
                onClicked: {
                    root.warning = root.check();
                    if (root.warning === "")
                        root.problem = root.apply();
                }
            }
        }
    }
}
