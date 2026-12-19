import Foundation

func runPhraseTests() throws {
    let quarters=[Array(repeating:RhythmNote(),count:4)]
    let eighths=[Array(repeating:RhythmNote(denominator:8),count:8)]
    let whole=[[RhythmNote(denominator:1)]]
    var config=RhythmConfig();config.players=[RhythmPlayerConfig(phrase:quarters),RhythmPlayerConfig(joinBar:9,phrase:eighths,repeatCount:2,nextPhrase:whole),RhythmPlayerConfig(joinBar:17,phrase:whole)]
    try config.linkPhrase(of:1,to:0)
    let linked=try config.resolvedPlayer(at:1)
    try expect(linked.phrase==quarters && linked.joinBar==9 && linked.repeatCount==2 && linked.nextPhrase==whole,"Shared phrase preserves referencing player's entry, repeats and suffix")
    try expect(config.players[1].phraseSourcePlayer==0,"Phrase link persists a stable source slot")
    try config.setPhrase(whole,for:1)
    try expect(config.players[0].phrase==whole && config.players[1].phrase==whole,"Editing through a linked player updates its source and materialized fallback")
    try expect(config.players[2].phrase==whole && config.players[2].phraseSourcePlayer==nil,"Unrelated player remains independent")
    try config.unlinkPhrase(of:1);try config.setPhrase(eighths,for:1)
    try expect(config.players[0].phrase==whole && config.players[1].phrase==eighths && config.players[1].phraseSourcePlayer==nil,"Unlink retains a current independent copy")

    var group=RhythmConfig();group.players=[RhythmPlayerConfig(phrase:quarters),RhythmPlayerConfig(phrase:eighths),RhythmPlayerConfig(phrase:whole)]
    try group.linkPhrase(of:1,to:0);try group.linkPhrase(of:2,to:1)
    let allMembers=try group.phraseUsers(for:0)
    try expect(allMembers==[0,1,2],"Links to a linked player resolve into one shared group")
    try group.unlinkPhrase(of:0)
    try expect(group.players[0].phraseSourcePlayer==nil && group.players[1].phraseSourcePlayer==nil && group.players[2].phraseSourcePlayer==1,"Detaching the original source promotes a remaining group member")
    try group.setPhrase(whole,for:0)
    let afterDetach=try group.resolvedPlayer(at:2)
    try expect(afterDetach.phrase==quarters,"Detached original source no longer changes the remaining group")
    try group.setPhrase(eighths,for:2)
    try expect(group.players[1].phrase==eighths && group.players[2].phrase==eighths && group.players[0].phrase==whole,"Remaining shared group continues to edit together")

    let before=group
    var cycleRejected=false
    do {try group.linkPhrase(of:1,to:2)}catch{cycleRejected=true}
    try expect(cycleRejected && group==before,"A self-referencing group link is rejected atomically")
    var malformed=group;malformed.players[0].phraseSourcePlayer=1;malformed.players[1].phraseSourcePlayer=0
    var bad=false;do {try malformed.validatePhraseLinks()}catch{bad=true}
    try expect(bad,"Cyclic phrase data is rejected")
    malformed=group;malformed.players[0].phraseSourcePlayer=8
    bad=false;do {try malformed.validatePhraseLinks()}catch{bad=true}
    try expect(bad,"Missing phrase source is rejected rather than silently replaced")
    let empty=RhythmConfig();let defaultPlayer=try empty.resolvedPlayer(at:0)
    try expect(defaultPlayer.phrase.isEmpty && defaultPlayer.joinBar==1,"Missing legacy players retain default quarter-note behavior")

    var persistent=RhythmConfig();persistent.players=[RhythmPlayerConfig(phrase:quarters),RhythmPlayerConfig(phrase:whole)]
    persistent.playerCount=2;try persistent.linkPhrase(of:1,to:0)
    persistent.players[0].phrase=eighths // An older caller may edit the owning slot directly.
    let reopened=try JSONDecoder().decode(RhythmConfig.self,from:JSONEncoder().encode(persistent))
    try expect(reopened.players[1].phraseSourcePlayer==0 && reopened.players[1].phrase==eighths,"Save and reopen resolves current source content even when fallback was stale")
    let legacy=try JSONDecoder().decode(RhythmConfig.self,from:Data("{\"playerCount\":1}".utf8))
    try expect(legacy.players.isEmpty,"Legacy files without phrase links still decode")

    persistent.melody=[RhythmMelodyNote(beat:RhythmFraction(numerator:0),duration:RhythmFraction(numerator:1),midiPitch:60)]
    try persistent.copyMelodyOnsets(to:1,from:RhythmFraction(numerator:0),through:RhythmFraction(numerator:4))
    try expect(persistent.players[0].phrase==persistent.players[1].phrase && persistent.players[1].phraseSourcePlayer==0,"Explicit onset writing respects an existing shared phrase link")
    let savedOrigin=RhythmRehearsalConfig(startBeat:RhythmFraction(numerator:0),endBeat:RhythmFraction(numerator:4),formalStartBar:11)
    let decodedOrigin=try JSONDecoder().decode(RhythmRehearsalConfig.self,from:JSONEncoder().encode(savedOrigin))
    try expect(decodedOrigin.formalStartBar==11,"Excerpt formal origin survives save and reopen")
    let oldOrigin=try JSONDecoder().decode(RhythmRehearsalConfig.self,from:Data("{\"startBeat\":{\"numerator\":0},\"endBeat\":{\"numerator\":4},\"preparationBeats\":0,\"gapSeconds\":0,\"repeatCount\":1,\"playbackRate\":1}".utf8))
    try expect(oldOrigin.formalStartBar==nil,"Legacy rehearsal origin remains nil for the UI default of bar 3")
}
