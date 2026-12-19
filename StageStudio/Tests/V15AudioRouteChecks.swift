import Foundation

@MainActor func runV15AudioRouteTests() throws {
    let builtIn = AudioDeviceProfile(name: "Built-in", uid: "builtin", sampleRate: 48000, bufferFrames: 128)
    let venue = AudioDeviceProfile(name: "Venue", uid: "venue", sampleRate: 48000, bufferFrames: 256)
    let missing = AudioDeviceProfile.route(preferredUID: "venue", outputs: [builtIn], defaultOutput: builtIn)
    try expect(missing.missingPreferred && missing.warning != nil && missing.output == builtIn,
               "首选声卡缺失时明确告警并识别系统默认候选，禁止静默回退")
    let selected = AudioDeviceProfile.route(preferredUID: "venue", outputs: [builtIn, venue], defaultOutput: builtIn)
    try expect(!selected.missingPreferred && selected.output == venue && selected.warning == nil,
               "首选声卡存在时按 UID 选择而非系统默认")
    try expect(AudioDeviceProfile.route(preferredUID: nil, outputs: [builtIn], defaultOutput: builtIn).output == builtIn,
               "明确选择系统默认输出仍受支持")
    let page = StagePage(name: "校准")
    let project = StageProject(title: "场地", acts: [ShowAct(name: "幕", scenes: [StageScene(name: "场", pages: [page])])])
    let model = try EditorStore(project: project, assets: StudioAssets(store: try PackageStore()))
    var devices = DeviceSnapshot()
    devices.audioWarning = missing.warning
    let report = PreflightReport.inspect(project, assets: model.assets, devices: devices)
    try expect(report.errors.contains { $0.target == .devices && $0.message == missing.warning },
               "正式放映预检阻止自动回退并提供明确说明")
    devices.silent = true
    try expect(!report.deviceIssues(devices).contains(where: \.blocking), "无声排练不需要声卡")
    model.displayNumber = 77
    model.safeArea = true
    model.button = 8
    model.stageGuides.edgeMask = StageEdgeMask(enabled: true, left: 9, right: 5)
    let profile = VenueProfileStore.capture(name: "巡演", from: model, audioProfile: venue)
    let encoded = try JSONEncoder().encode(profile)
    let reopened = try JSONDecoder().decode(VenueAudioProfile.self, from: encoded)
    model.displayNumber = 12
    model.safeArea = false
    model.button = 2
    model.stageGuides.edgeMask = StageEdgeMask()
    VenueProfileStore.apply(reopened, to: model)
    try expect(model.displayNumber == 77 && model.safeArea && model.button == 8,
               "场地档案往返保存并应用观众屏、安全框与 SDL 键号")
    try expect(model.stageGuides.edgeMask.enabled && model.stageGuides.edgeMask.left == 9, "场地档案恢复实际边缘遮挡范围")
    var legacyJSON = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
    for key in ["audienceDisplayID", "safeArea", "edgeMask", "controllerButton", "capturesAudienceDisplay"] { legacyJSON.removeValue(forKey: key) }
    let legacy = try JSONDecoder().decode(VenueAudioProfile.self, from: JSONSerialization.data(withJSONObject: legacyJSON))
    model.displayNumber = 99
    model.safeArea = false
    model.button = 4
    VenueProfileStore.apply(legacy, to: model)
    try expect(model.displayNumber == 99 && !model.safeArea && model.button == 4,
               "旧场地档案缺少新增字段时保留当前屏幕、安全框与按键")
    model.displayNumber = nil
    let automatic = VenueProfileStore.capture(name: "自动屏幕", from: model, audioProfile: venue)
    model.displayNumber = 99
    VenueProfileStore.apply(automatic, to: model)
    try expect(model.displayNumber == nil, "新档案明确保存自动屏幕选择")
}
