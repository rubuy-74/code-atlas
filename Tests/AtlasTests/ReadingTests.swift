import AppKit
import CoreGraphics
import Testing
@testable import Atlas

@Suite("Reading Graph", .serialized)
struct ReadingTests {
    private func makeReadingBlock(
        role: String,
        title: String,
        file: String,
        firstLine: Int,
        lineCount: Int,
        highlightLine: Int,
        marks: [Int: Character] = [:]
    ) -> AtlasReadingBlock {
        let lines = (0..<lineCount).map { "  const line\(firstLine + $0) = \($0);" }
        let diff = String((0..<lineCount).map { offset in
            marks[firstLine + offset] ?? " "
        })
        return AtlasReadingBlock(
            role: role,
            title: title,
            file: file,
            diff: diff,
            lines: lines,
            firstLine: firstLine,
            highlightLine: highlightLine,
            anchorLine: highlightLine
        )
    }

    private func makeStepWithReading(id: String = "src/core.ts:10", title: String = "handleRequest") -> AtlasReviewStep {
        let blocks = [
            makeReadingBlock(
                role: "caller",
                title: "dispatch",
                file: "src/caller.ts",
                firstLine: 100,
                lineCount: 36,
                highlightLine: 124,
                marks: [122: "-", 124: "+", 126: "+", 100: "+", 135: "-"]
            ),
            makeReadingBlock(
                role: "state",
                title: "SessionState",
                file: "src/state.ts",
                firstLine: 10,
                lineCount: 8,
                highlightLine: 13,
                marks: [13: "+"]
            ),
            makeReadingBlock(
                role: "focus",
                title: title,
                file: "src/core.ts",
                firstLine: 10,
                lineCount: 30,
                highlightLine: 25,
                marks: [12: "-", 25: "+", 39: "+"]
            ),
            makeReadingBlock(
                role: "use",
                title: "saveAudit",
                file: "src/audit.ts",
                firstLine: 50,
                lineCount: 34,
                highlightLine: 68,
                marks: [67: "-", 68: "+", 80: "+"]
            ),
            makeReadingBlock(
                role: "use",
                title: "formatReply",
                file: "src/reply.ts",
                firstLine: 1,
                lineCount: 6,
                highlightLine: 4,
                marks: [4: "+"]
            ),
        ]
        return AtlasReviewStep(
            id: id,
            file: "src/core.ts",
            startLine: 10,
            endLine: 39,
            title: title,
            added: 5,
            removed: 2,
            callers: 1,
            reading: blocks
        )
    }

    private func makeIndex(steps: [AtlasReviewStep]) -> AtlasIndex {
        func file(_ path: String, lines count: Int) -> AtlasFile {
            AtlasFile(
                path: path,
                lines: (1...count).map { "  const v\($0) = \($0);" },
                symbols: [],
                diff: String(repeating: " ", count: count),
                realLines: Array(1...count)
            )
        }
        return AtlasIndex(
            files: [
                file("src/core.ts", lines: 50),
                file("src/other.ts", lines: 30),
                file("src/tail.ts", lines: 40),
            ],
            calls: [],
            refs: [],
            review: steps
        )
    }

    private func assertNoOverlaps(_ nodes: [SymbolGraphNode]) {
        for i in nodes.indices {
            for j in (i + 1)..<nodes.count {
                #expect(!nodes[i].frame.intersects(nodes[j].frame))
            }
        }
    }

    @MainActor
    private func makeViewer(_ index: AtlasIndex) -> Viewer {
        let viewer = Viewer(index: index)
        viewer.frame = NSRect(x: 0, y: 0, width: 1000, height: 700)
        viewer.layoutSubtreeIfNeeded()
        return viewer
    }

    private func keyEvent(_ key: String, modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: key,
            charactersIgnoringModifiers: key,
            isARepeat: false,
            keyCode: 0
        )!
    }

    @Test("Builds reading graph with expected roles, highlights, diff marks on fold and expand")
    func readingGraphFoldAndExpand() {
        let step = makeStepWithReading()
        let emptyStep = AtlasReviewStep(
            id: "src/other.ts:1", file: "src/other.ts", startLine: 1, endLine: 5,
            title: "empty", added: 1, removed: 0, callers: 0, reading: nil
        )
        let graph = SymbolGraphIndex(index: makeIndex(steps: [step, emptyStep]))

        #expect(graph.reading(emptyStep) == nil)

        guard let collapsed = graph.reading(step, expanded: []) else {
            Issue.record("Expected reading neighborhood")
            return
        }

        #expect(collapsed.focusID == AtlasScene.readingPrefix + step.id)
        #expect(collapsed.focusName == step.title)
        #expect(collapsed.nodes.count == 5)
        #expect(collapsed.nodes.map(\.role) == [.incoming, .incoming, .focus, .outgoing, .outgoing])

        // Focus block is never folded even when longer than collapsedReadingLines.
        let focus = collapsed.nodes[2]
        #expect(focus.fold == .none)
        #expect(focus.sourceBlock?.lines.count == 30)
        #expect(focus.sourceBlock?.firstLine == 10)
        #expect(focus.sourceBlock?.highlightLine == 25)
        #expect(focus.sourceBlock?.diffMarks == Array(step.reading![2].diff.utf8))
        #expect(focus.fileTag == "src/core.ts:25")

        // Short non-focus blocks stay unfolded.
        #expect(collapsed.nodes[1].fold == .none)
        #expect(collapsed.nodes[4].fold == .none)

        // Long non-focus blocks fold around highlightLine while preserving aligned diff marks.
        let caller = collapsed.nodes[0]
        let callerRaw = step.reading![0]
        #expect(caller.fold == .collapsed(hidden: 36 - SymbolGraphIndex.collapsedReadingLines))
        guard let foldedBlock = caller.sourceBlock else {
            Issue.record("Expected caller source block")
            return
        }
        #expect(foldedBlock.lines.count == SymbolGraphIndex.collapsedReadingLines)
        #expect(foldedBlock.highlightLine == 124)
        #expect((foldedBlock.firstLine...foldedBlock.lastLine).contains(124))
        #expect(foldedBlock.diffMarks.count == foldedBlock.lines.count)
        let rawMarks = Array(callerRaw.diff.utf8)
        for offset in 0..<foldedBlock.lines.count {
            let lineNum = foldedBlock.firstLine + offset
            let rawIdx = lineNum - callerRaw.firstLine
            #expect(foldedBlock.lines[offset] == callerRaw.lines[rawIdx])
            #expect(foldedBlock.diffMarks[offset] == rawMarks[rawIdx])
        }
        #expect(foldedBlock.diffMarks[122 - foldedBlock.firstLine] == UInt8(ascii: "-"))
        #expect(foldedBlock.diffMarks[124 - foldedBlock.firstLine] == UInt8(ascii: "+"))
        #expect(foldedBlock.diffMarks[126 - foldedBlock.firstLine] == UInt8(ascii: "+"))

        // Expanding restores full lines, firstLine, highlightLine, and full diff marks.
        let useID = collapsed.nodes[3].id
        guard let expanded = graph.reading(step, expanded: [caller.id, useID]) else {
            Issue.record("Expected expanded reading neighborhood")
            return
        }
        let expandedCaller = expanded.nodes[0]
        #expect(expandedCaller.fold == .expanded)
        #expect(expandedCaller.sourceBlock?.lines.count == 36)
        #expect(expandedCaller.sourceBlock?.firstLine == 100)
        #expect(expandedCaller.sourceBlock?.highlightLine == 124)
        #expect(expandedCaller.sourceBlock?.diffMarks == rawMarks)
        #expect(expandedCaller.frame.height > caller.frame.height)

        let expandedUse = expanded.nodes[3]
        #expect(expandedUse.fold == .expanded)
        #expect(expandedUse.sourceBlock?.lines.count == 34)
        #expect(expandedUse.sourceBlock?.highlightLine == 68)
        #expect(expandedUse.sourceBlock?.diffMarks == Array(step.reading![3].diff.utf8))
        #expect(expandedUse.frame.height > collapsed.nodes[3].frame.height)
    }

    @Test("Places caller/state left, focus center, use right without overlaps when collapsed or expanded")
    func positionsAndNoOverlaps() {
        let step = makeStepWithReading()
        let graph = SymbolGraphIndex(index: makeIndex(steps: [step]))

        let collapsed = graph.reading(step, expanded: [])!
        let allIDs = Set(collapsed.nodes.map(\.id))
        let expanded = graph.reading(step, expanded: allIDs)!

        for neighborhood in [collapsed, expanded] {
            let caller = neighborhood.nodes[0]
            let state = neighborhood.nodes[1]
            let focus = neighborhood.nodes[2]
            let use0 = neighborhood.nodes[3]
            let use1 = neighborhood.nodes[4]

            // Focus centered on x = 0.
            #expect(abs(focus.frame.midX) < 0.001)

            // Left column (caller, state) sits left of focus with xGap.
            #expect(abs((focus.frame.minX - caller.frame.maxX) - ReadingLayout.xGap) < 0.001)
            #expect(abs((focus.frame.minX - state.frame.maxX) - ReadingLayout.xGap) < 0.001)

            // Right column (uses) sits right of focus with xGap.
            #expect(abs((use0.frame.minX - focus.frame.maxX) - ReadingLayout.xGap) < 0.001)
            #expect(abs((use1.frame.minX - focus.frame.maxX) - ReadingLayout.xGap) < 0.001)

            // Within each column, earlier items sit above later items (world y is up) separated by yGap.
            #expect(abs((caller.frame.minY - state.frame.maxY) - ReadingLayout.yGap) < 0.001)
            #expect(abs((use0.frame.minY - use1.frame.maxY) - ReadingLayout.yGap) < 0.001)

            assertNoOverlaps(neighborhood.nodes)

            for node in neighborhood.nodes {
                #expect(neighborhood.posBySymbol[node.id] == CGPoint(x: node.frame.midX, y: node.frame.midY))
                #expect(neighborhood.bounds.contains(node.frame))
            }
        }
    }

    @Test("Viewer R toggles reading mode, N skips non-reading steps, and P steps back")
    @MainActor
    func viewerNavigation() {
        let step0 = makeStepWithReading(id: "src/core.ts:10", title: "firstReading")
        let step1 = AtlasReviewStep(
            id: "src/other.ts:1", file: "src/other.ts", startLine: 1, endLine: 10,
            title: "noReadingNil", added: 3, removed: 0, callers: 0, reading: nil
        )
        let step2 = AtlasReviewStep(
            id: "src/other.ts:15", file: "src/other.ts", startLine: 15, endLine: 25,
            title: "noReadingEmpty", added: 2, removed: 0, callers: 0, reading: []
        )
        let step3 = makeStepWithReading(id: "src/tail.ts:5", title: "secondReading")

        let viewer = makeViewer(makeIndex(steps: [step0, step1, step2, step3]))
        #expect(!viewer.isReadingOpen)

        // R opens the first step that has reading.
        viewer.keyDown(with: keyEvent("r"))
        viewer.cancelTransition()
        #expect(viewer.isReadingOpen)
        #expect(viewer.currentReviewStep?.id == step0.id)

        // P at the first reading step clamps in place.
        viewer.keyDown(with: keyEvent("p"))
        viewer.cancelTransition()
        #expect(viewer.isReadingOpen)
        #expect(viewer.currentReviewStep?.id == step0.id)

        // N skips both non-reading steps (nil and empty) and lands on step3.
        viewer.keyDown(with: keyEvent("n"))
        viewer.cancelTransition()
        #expect(viewer.isReadingOpen)
        #expect(viewer.currentReviewStep?.id == step3.id)

        // N at the last reading step clamps in place.
        viewer.keyDown(with: keyEvent("n"))
        viewer.cancelTransition()
        #expect(viewer.isReadingOpen)
        #expect(viewer.currentReviewStep?.id == step3.id)

        // P skips back over non-reading steps to step0.
        viewer.keyDown(with: keyEvent("p"))
        viewer.cancelTransition()
        #expect(viewer.isReadingOpen)
        #expect(viewer.currentReviewStep?.id == step0.id)

        // R closes reading mode.
        viewer.keyDown(with: keyEvent("r"))
        viewer.cancelTransition()
        #expect(!viewer.isReadingOpen)

        // R while parked on a non-reading step (nil or empty) stays put instead of jumping to step0.
        viewer.goToReviewStep(1)
        viewer.cancelTransition()
        viewer.keyDown(with: keyEvent("r"))
        viewer.cancelTransition()
        #expect(!viewer.isReadingOpen)
        #expect(viewer.currentReviewStep?.id == step1.id)

        viewer.goToReviewStep(2)
        viewer.cancelTransition()
        viewer.keyDown(with: keyEvent("r"))
        viewer.cancelTransition()
        #expect(!viewer.isReadingOpen)
        #expect(viewer.currentReviewStep?.id == step2.id)

        // R while parked on a later reading step opens that step directly.
        viewer.goToReviewStep(3)
        viewer.cancelTransition()
        viewer.keyDown(with: keyEvent("r"))
        viewer.cancelTransition()
        #expect(viewer.isReadingOpen)
        #expect(viewer.currentReviewStep?.id == step3.id)
    }

    @Test("Reading mode drills on double click or G over matching file+title, returns with Ctrl-O, keeps click zoom and E")
    @MainActor
    func readingDrillAndReturn() {
        let entryStep = makeStepWithReading(id: "src/core.ts:10", title: "handleRequest")
        let wrongFileStep = AtlasReviewStep(
            id: "src/wrong.ts:50", file: "src/wrong.ts", startLine: 1, endLine: 10,
            title: "saveAudit", added: 2, removed: 0, callers: 0,
            reading: [makeReadingBlock(role: "focus", title: "saveAudit", file: "src/wrong.ts", firstLine: 1, lineCount: 6, highlightLine: 3)]
        )
        let noReadingMatchStep = AtlasReviewStep(
            id: "src/audit.ts:50", file: "src/audit.ts", startLine: 1, endLine: 10,
            title: "saveAudit", added: 2, removed: 0, callers: 0, reading: nil
        )
        let callerStep = AtlasReviewStep(
            id: "src/caller.ts:100", file: "src/caller.ts", startLine: 1, endLine: 20,
            title: "dispatch", added: 3, removed: 1, callers: 0,
            reading: [makeReadingBlock(role: "focus", title: "dispatch", file: "src/caller.ts", firstLine: 1, lineCount: 10, highlightLine: 5)]
        )
        let replyStep = AtlasReviewStep(
            id: "src/reply.ts:1", file: "src/reply.ts", startLine: 1, endLine: 10,
            title: "formatReply", added: 1, removed: 0, callers: 0,
            reading: [makeReadingBlock(role: "focus", title: "formatReply", file: "src/reply.ts", firstLine: 1, lineCount: 6, highlightLine: 4)]
        )

        func file(_ path: String, lines count: Int) -> AtlasFile {
            AtlasFile(
                path: path,
                lines: (1...count).map { "  const v\($0) = \($0);" },
                symbols: [],
                diff: String(repeating: " ", count: count),
                realLines: Array(1...count)
            )
        }
        let index = AtlasIndex(
            files: [
                file("src/core.ts", lines: 50),
                file("src/wrong.ts", lines: 20),
                file("src/audit.ts", lines: 20),
                file("src/caller.ts", lines: 30),
                file("src/reply.ts", lines: 20),
            ],
            calls: [],
            refs: [],
            review: [entryStep, wrongFileStep, noReadingMatchStep, callerStep, replyStep]
        )
        let viewer = makeViewer(index)
        let graph = SymbolGraphIndex(index: index)
        guard let neighborhood = graph.reading(entryStep) else {
            Issue.record("Expected reading neighborhood")
            return
        }

        viewer.openReading(stepIndex: 0)
        viewer.cancelTransition()
        #expect(viewer.currentReviewStep?.id == entryStep.id)
        let entryCenter = viewer.currentCenter
        let entryScale = viewer.currentScale

        func screenPoint(for node: SymbolGraphNode) -> CGPoint {
            viewer.worldToScreen(CGPoint(x: node.frame.midX, y: node.frame.midY))
        }

        let callerNode = neighborhood.nodes[0] // dispatch in src/caller.ts (foldable, matches callerStep)
        let auditNode = neighborhood.nodes[3]  // saveAudit in src/audit.ts (wrongFileStep & noReadingMatchStep must not match)
        let replyNode = neighborhood.nodes[4]  // formatReply in src/reply.ts (matches replyStep)

        // Exact file + title + hasReading required: neither wrong-file nor non-reading step drills.
        let auditPoint = screenPoint(for: auditNode)
        viewer.handleHover(at: auditPoint)
        viewer.keyDown(with: keyEvent("g"))
        #expect(viewer.currentReviewStep?.id == entryStep.id)
        viewer.handleDoubleClick(at: auditPoint)
        #expect(viewer.currentReviewStep?.id == entryStep.id)

        // E over hovered foldable node stays on the current step and toggles its fold.
        let callerPoint = screenPoint(for: callerNode)
        let updatesBeforeFold = viewer.sceneUpdateCount
        viewer.handleHover(at: callerPoint)
        viewer.keyDown(with: keyEvent("e"))
        #expect(viewer.currentReviewStep?.id == entryStep.id)
        #expect(viewer.sceneUpdateCount > updatesBeforeFold)
        // Collapse it back so geometry matches initial neighborhood.
        viewer.keyDown(with: keyEvent("e"))

        // Single click zooms without drilling; double click drills and Ctrl-O returns to entry view.
        let callerPointAfterFold = screenPoint(for: callerNode)
        viewer.handleClick(at: callerPointAfterFold)
        #expect(viewer.currentReviewStep?.id == entryStep.id)
        viewer.handleDoubleClick(at: callerPointAfterFold)
        viewer.cancelTransition()
        #expect(viewer.isReadingOpen)
        #expect(viewer.currentReviewStep?.id == callerStep.id)

        viewer.keyDown(with: keyEvent("o", modifiers: .control))
        viewer.cancelTransition()
        #expect(viewer.isReadingOpen)
        #expect(viewer.currentReviewStep?.id == entryStep.id)
        #expect(abs(viewer.currentCenter.x - entryCenter.x) < 0.01)
        #expect(abs(viewer.currentScale - entryScale) < 0.001)

        // G over hovered matching node drills into that step, and Ctrl-O returns.
        let replyPoint = screenPoint(for: replyNode)
        viewer.handleHover(at: replyPoint)
        viewer.keyDown(with: keyEvent("g"))
        viewer.cancelTransition()
        #expect(viewer.isReadingOpen)
        #expect(viewer.currentReviewStep?.id == replyStep.id)

        viewer.keyDown(with: keyEvent("o", modifiers: .control))
        viewer.cancelTransition()
        #expect(viewer.isReadingOpen)
        #expect(viewer.currentReviewStep?.id == entryStep.id)
    }
}
