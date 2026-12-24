import AppKit
import Foundation

/// Read-only inspection, catalog, deterministic 32:10 layout linting, preflight, and beat analysis.
enum AgentInspection {

    // MARK: - Show Outline

    static func getShowOutline(project: StageProject, assets: StudioAssets) -> JSONValue {
        let preflight = PreflightReport.inspect(project, assets: assets, devices: DeviceSnapshot())
        let blockingByPage = Dictionary(grouping: preflight.documentIssues.filter(\.blocking), by: { $0.pageID })
        let warnByPage = Dictionary(grouping: preflight.documentIssues.filter { !$0.blocking }, by: { $0.pageID })
        var pageNumber = 0
        let actsJSON: [JSONValue] = project.acts.map { act in
            let scenesJSON: [JSONValue] = act.scenes.map { scene in
                let slidesJSON: [JSONValue] = scene.pages.map { page in
                    pageNumber += 1
                    var obj: [String: JSONValue] = [
                        "index": .int(pageNumber),
                        "id": .string(page.id.uuidString),
                        "name": .string(page.name),
                        "background": .string(page.background),
                        "transition": .string(page.transition.rawValue),
                        "transitionDuration": .double(page.transitionDuration),
                        "advance": .string(page.advance.rawValue),
                        "advanceAt": .double(page.advanceAt),
                        "layerCount": .int(page.layers.count),
                        "subtitleCount": .int(page.subtitleTrack?.items.count ?? 0),
                        "cueCount": .int(page.stageCues?.count ?? 0),
                        "hasNotes": .bool(!page.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty),
                        "hasGame": .bool(page.game != nil),
                        "hasMusic": .bool(page.musicLayer != nil),
                        "blockingIssues": .int(blockingByPage[page.id]?.count ?? 0),
                        "warnings": .int(warnByPage[page.id]?.count ?? 0)
                    ]
                    if let masterID = page.masterID {
                        obj["masterID"] = .string(masterID.uuidString)
                        obj["masterName"] = .string(project.master(for: page)?.name ?? "")
                    }
                    if let game = page.game {
                        let summary = GameRegistry.standard.module(game.typeID)?.describe(game) ?? game.typeID
                        obj["gameTypeID"] = .string(game.typeID)
                        obj["gameTemplateID"] = .string(game.templateID)
                        obj["gameSummary"] = .string(summary)
                        if let set = page.difficultySet {
                            obj["difficulty"] = .string(set.activeName ?? "")
                            obj["difficultyCount"] = .int(set.versions.count)
                        }
                    }
                    return .object(obj)
                }
                return .object([
                    "id": .string(scene.id.uuidString),
                    "name": .string(scene.name),
                    "slides": .array(slidesJSON)
                ])
            }
            return .object([
                "id": .string(act.id.uuidString),
                "name": .string(act.name),
                "scenes": .array(scenesJSON)
            ])
        }

        let mastersJSON: [JSONValue] = (project.design?.masters ?? []).map { master in
            .object([
                "id": .string(master.id.uuidString),
                "name": .string(master.name),
                "background": .string(master.background),
                "layerCount": .int(master.layers.count)
            ])
        }
        let stylesJSON: [JSONValue] = (project.design?.textStyles ?? []).map { style in
            .object([
                "id": .string(style.id.uuidString),
                "name": .string(style.name),
                "fontName": .string(style.format.fontName),
                "fontSize": .double(style.format.fontSize),
                "color": .string(style.format.color),
                "bold": .bool(style.format.bold),
                "italic": .bool(style.format.italic),
                "alignment": .string(style.alignment.rawValue),
                "anchor": .string(style.anchor.rawValue),
                "lineHeight": .double(style.lineHeight)
            ])
        }
        let assetsJSON: [JSONValue] = project.assets.map { asset in
            var obj: [String: JSONValue] = [
                "id": .string(asset.id.uuidString),
                "name": .string(asset.name),
                "path": .string(asset.path),
                "kind": .string(asset.resourceKind?.englishName.lowercased() ?? "unknown")
            ]
            if let dur = assets.durations[asset.id] {
                obj["duration"] = .double(dur)
            }
            return .object(obj)
        }
        return .object([
            "id": .string(project.id.uuidString),
            "kind": .string(project.kind.rawValue),
            "title": .string(project.title),
            "stageSize": .object(["width": .int(2560), "height": .int(800)]),
            "actCount": .int(project.acts.count),
            "slideCount": .int(project.pages.count),
            "acts": .array(actsJSON),
            "masters": .array(mastersJSON),
            "textStyles": .array(stylesJSON),
            "assets": .array(assetsJSON),
            "preflight": .object([
                "blockingCount": .int(preflight.documentIssues.filter(\.blocking).count),
                "warningCount": .int(preflight.documentIssues.filter { !$0.blocking }.count)
            ])
        ])
    }

    // MARK: - Slide Detail

    static func getSlideDetail(project: StageProject, pageID: UUID, assets: StudioAssets) throws -> JSONValue {
        guard let loc = project.locate(pageID) else {
            throw AgentError.notFound(L("找不到指定页面。", "Slide not found."))
        }
        let page = project[loc]
        let index = (project.pages.firstIndex(where: { $0.id == pageID }) ?? 0) + 1
        let resolved = project.resolvedPage(page)

        let layersJSON: [JSONValue] = page.layers.enumerated().map { zIndex, layer in
            layerJSON(layer, zIndex: zIndex, assets: assets)
        }

        let groupsJSON: [JSONValue] = (page.layerGroups ?? []).map { group in
            .object([
                "id": .string(group.id.uuidString),
                "name": .string(group.name),
                "collapsed": .bool(group.collapsed)
            ])
        }

        var result: [String: JSONValue] = [
            "index": .int(index),
            "id": .string(page.id.uuidString),
            "actName": .string(project.acts[loc.act].name),
            "sceneName": .string(project.acts[loc.act].scenes[loc.scene].name),
            "name": .string(page.name),
            "background": .string(page.background),
            "resolvedBackground": .string(resolved.background),
            "transition": .string(page.transition.rawValue),
            "transitionDuration": .double(page.transitionDuration),
            "transitionDirection": .string((page.transitionDirection ?? .left).rawValue),
            "transitionEasing": .string((page.transitionEasing ?? .linear).rawValue),
            "advance": .string(page.advance.rawValue),
            "advanceAt": .double(page.advanceAt),
            "mixVolume": .double(page.mixVolume ?? 1.0),
            "notes": .string(page.notes),
            "layerGroups": .array(groupsJSON),
            "layers": .array(layersJSON),
            "stageCues": .array((page.stageCues ?? []).map { cue in
                .object([
                    "id": .string(cue.id.uuidString),
                    "time": .double(cue.time),
                    "leadTime": .double(cue.leadTime),
                    "kind": .string(cue.kind.rawValue),
                    "text": .string(cue.text)
                ])
            })
        ]

        if let masterID = page.masterID {
            let options = page.masterOptions ?? MasterInheritance()
            result["master"] = .object([
                "id": .string(masterID.uuidString),
                "name": .string(project.master(for: page)?.name ?? ""),
                "inheritBackground": .bool(options.background),
                "inheritLayers": .bool(options.layers)
            ])
        }
        if let track = page.subtitleTrack {
            result["subtitleTrack"] = .object([
                "enabled": .bool(track.enabled),
                "style": .object([
                    "position": .string(track.style.position.rawValue),
                    "fontSize": .double(track.style.fontSize),
                    "bold": .bool(track.style.bold),
                    "color": .string(track.style.color),
                    "background": .string(track.style.background),
                    "backgroundOpacity": .double(track.style.backgroundOpacity),
                    "margin": .double(track.style.margin)
                ]),
                "items": .array(track.items.map { item in
                    .object([
                        "id": .string(item.id.uuidString),
                        "start": .double(item.start),
                        "end": .double(item.end),
                        "text": .string(item.text)
                    ])
                })
            ])
        }
        if let game = page.game {
            result["gameSummary"] = .object([
                "typeID": .string(game.typeID),
                "templateID": .string(game.templateID),
                "description": .string(GameRegistry.standard.module(game.typeID)?.describe(game) ?? game.typeID),
                "objectCount": .int(game.visuals?.objects.count ?? 0),
                "actionCount": .int(game.visuals?.actions.count ?? 0),
                "bindingCount": .int(game.visuals?.bindings.count ?? 0)
            ])
        }
        return .object(result)
    }

    static func layerJSON(_ layer: StageLayer, zIndex: Int, assets: StudioAssets) -> JSONValue {
        let t = layer.transform
        let rect = t.rect
        var obj: [String: JSONValue] = [
            "id": .string(layer.id.uuidString),
            "zIndex": .int(zIndex),
            "kind": .string(layer.kind.rawValue),
            "name": .string(layer.name),
            "locked": .bool(layer.locked),
            "hidden": .bool(layer.hidden),
            "transform": .object([
                "x": .double(t.x), "y": .double(t.y),
                "width": .double(t.width), "height": .double(t.height),
                "rotation": .double(t.rotation), "opacity": .double(t.opacity)
            ]),
            "bounds": .object([
                "left": .double(rect.minX), "top": .double(rect.minY),
                "right": .double(rect.maxX), "bottom": .double(rect.maxY)
            ]),
            "start": .double(layer.start),
            "duration": .double(layer.duration),
            "entrance": .string(layer.entrance.rawValue),
            "exit": .string(layer.exit.rawValue),
            "motionDuration": .double(layer.motionDuration)
        ]
        if let gid = layer.groupID { obj["groupID"] = .string(gid.uuidString) }
        if let assetID = layer.assetID { obj["assetID"] = .string(assetID.uuidString) }
        if let magicKey = layer.magicKey { obj["magicKey"] = .string(magicKey) }
        if layer.kind == .image {
            obj["stretchImage"] = .bool(layer.stretchImage == true)
            obj["crop"] = .object([
                "left": .double(layer.crop.left), "top": .double(layer.crop.top),
                "right": .double(layer.crop.right), "bottom": .double(layer.crop.bottom)
            ])
        }
        if layer.kind == .text {
            obj["text"] = .string(layer.text)
            obj["color"] = .string(layer.color)
            obj["fontSize"] = .double(layer.fontSize)
            obj["fontName"] = .string(layer.fontName)
            obj["bold"] = .bool(layer.bold)
            obj["alignment"] = .string(layer.alignment.rawValue)
            if let styleID = layer.textStyleID { obj["textStyleID"] = .string(styleID.uuidString) }
            if let d = layer.textDetails {
                obj["textDetails"] = .object([
                    "italic": .bool(d.italic),
                    "underline": .bool(d.underline),
                    "strikethrough": .bool(d.strikethrough),
                    "tracking": .double(d.tracking),
                    "lineHeight": .double(d.lineHeight),
                    "anchor": .string(d.anchor.rawValue),
                    "autoHeight": .bool(d.autoHeight),
                    "spanCount": .int(d.spans.count)
                ])
            }
        }
        if layer.kind.isMedia {
            obj["trimStart"] = .double(layer.trimStart)
            obj["loop"] = .bool(layer.loop)
            obj["volume"] = .double(layer.volume)
            obj["fadeIn"] = .double(layer.fadeIn)
            obj["fadeOut"] = .double(layer.fadeOut)
            obj["continueAcrossPages"] = .bool(layer.continueAcrossPages)
            if let assetID = layer.assetID, let dur = assets.duration(assetID) {
                obj["mediaDuration"] = .double(dur)
            }
        }
        if !layer.keyframes.isEmpty {
            obj["keyframes"] = .array(layer.keyframes.sorted { $0.time < $1.time }.map { kf in
                var entry: [String: JSONValue] = [
                    "id": .string(kf.id.uuidString),
                    "time": .double(kf.time),
                    "transform": .object([
                        "x": .double(kf.transform.x), "y": .double(kf.transform.y),
                        "width": .double(kf.transform.width), "height": .double(kf.transform.height),
                        "rotation": .double(kf.transform.rotation), "opacity": .double(kf.transform.opacity)
                    ])
                ]
                if let c = kf.curve {
                    entry["curve"] = .object(["x1": .double(c.x1), "y1": .double(c.y1), "x2": .double(c.x2), "y2": .double(c.y2)])
                }
                if let p = kf.path {
                    entry["path"] = .object(["dx1": .double(p.dx1), "dy1": .double(p.dy1), "dx2": .double(p.dx2), "dy2": .double(p.dy2)])
                }
                return .object(entry)
            })
        }
        if let trigger = layer.animationTrigger {
            var tObj: [String: JSONValue] = [
                "kind": .string(trigger.kind.rawValue),
                "step": .int(trigger.step),
                "musicTime": .double(trigger.musicTime),
                "event": .string(trigger.event),
                "delay": .double(trigger.delay),
                "retrigger": .string(trigger.retrigger.rawValue)
            ]
            if let cueID = trigger.cueID { tObj["cueID"] = .string(cueID.uuidString) }
            if let p = trigger.player { tObj["player"] = .int(p) }
            obj["animationTrigger"] = .object(tObj)
        }
        if let beat = layer.beatMotion {
            obj["beatMotion"] = .object([
                "effect": .string(beat.effect.rawValue),
                "strength": .double(beat.strength),
                "interval": .string(beat.interval.rawValue),
                "accent": .bool(beat.accent)
            ])
        }
        if let vis = layer.visualizer {
            obj["visualizer"] = .object([
                "style": .string(vis.style.rawValue),
                "barCount": .int(vis.barCount),
                "smoothing": .double(vis.smoothing),
                "primaryHex": .string(vis.primaryHex),
                "secondaryHex": .string(vis.secondaryHex),
                "gain": .double(vis.gain),
                "reactiveToBeats": .bool(vis.reactiveToBeats)
            ])
        }
        return .object(obj)
    }

    // MARK: - Game Detail

    static func getGameDetail(project: StageProject, pageID: UUID, assets: StudioAssets) throws -> JSONValue {
        guard let loc = project.locate(pageID) else {
            throw AgentError.notFound(L("找不到指定页面。", "Slide not found."))
        }
        let page = project[loc]
        guard let game = page.game else {
            throw AgentError.invalid(L("页面「\(page.name)」不是游戏页。", "Slide “\(page.name)” is not a game slide."))
        }
        let module = GameRegistry.standard.module(game.typeID)
        let visuals = module.map { game.resolvedVisuals($0) } ?? (game.visuals ?? GameVisuals())

        var validationErrors: [String] = []
        if let module {
            do { try module.validation(game, duration: assets.musicDuration(on: page)) }
            catch { validationErrors.append(error.localizedDescription) }
        } else {
            validationErrors.append(L("未安装游戏类型：\(game.typeID)", "Game type not installed: \(game.typeID)"))
        }

        var result: [String: JSONValue] = [
            "slideID": .string(page.id.uuidString),
            "slideName": .string(page.name),
            "typeID": .string(game.typeID),
            "templateID": .string(game.templateID),
            "effectVolume": .double(game.effectVolume),
            "hiddenSlots": .array(game.hiddenSlots.sorted().map(JSONValue.string)),
            "customImageSlots": .object(game.images.mapValues { .string($0.uuidString) }),
            "templateImageSlots": .object((game.templateImages ?? [:]).mapValues { .string($0.uuidString) }),
            "validationIssues": .array(validationErrors.map(JSONValue.string)),
            "musicDuration": assets.musicDuration(on: page).map(JSONValue.double) ?? .null,
            "visuals": .object([
                "neutral": .bool(visuals.neutral),
                "pitchedStaff": .bool(visuals.pitchedStaff),
                "expandedStaff": .bool(visuals.expandedStaff),
                "objects": .array(visuals.objects.map { obj in
                    .object([
                        "id": .string(obj.id),
                        "name": .string(obj.name),
                        "locked": .bool(obj.locked),
                        "custom": .bool(obj.custom),
                        "player": obj.player.map(JSONValue.int) ?? .null,
                        "pose": .object([
                            "x": .double(obj.pose.x), "y": .double(obj.pose.y),
                            "width": .double(obj.pose.width), "height": .double(obj.pose.height),
                            "rotation": .double(obj.pose.rotation), "opacity": .double(obj.pose.opacity)
                        ]),
                        "bounds": .object([
                            "left": .double(obj.pose.rect.minX), "top": .double(obj.pose.rect.minY),
                            "right": .double(obj.pose.rect.maxX), "bottom": .double(obj.pose.rect.maxY)
                        ]),
                        "flipX": .bool(obj.flipX),
                        "flipY": .bool(obj.flipY),
                        "anchorX": .double(obj.anchorX),
                        "anchorY": .double(obj.anchorY),
                        "states": .array(obj.states.sorted().map(JSONValue.string))
                    ])
                }),
                "actions": .array(visuals.actions.map { action in
                    .object([
                        "id": .string(action.id.uuidString),
                        "event": .string(action.event),
                        "target": .string(action.target),
                        "motion": .string(action.motion.rawValue),
                        "player": action.player.map(JSONValue.int) ?? .null,
                        "enabled": .bool(action.enabled),
                        "delay": .double(action.delay),
                        "duration": .double(action.duration),
                        "curve": .string(action.curve.rawValue),
                        "amount": .double(action.amount),
                        "dx": .double(action.dx),
                        "dy": .double(action.dy),
                        "angle": .double(action.angle),
                        "minCombo": .int(action.minCombo)
                    ])
                }),
                "bindings": .array(visuals.bindings.map { binding in
                    .object([
                        "id": .string(binding.id.uuidString),
                        "metric": .string(binding.metric),
                        "target": .string(binding.target),
                        "property": .string(binding.property.rawValue),
                        "sourceMin": .double(binding.sourceMin),
                        "sourceMax": .double(binding.sourceMax),
                        "lower": .double(binding.lower),
                        "upper": .double(binding.upper),
                        "enabled": .bool(binding.enabled)
                    ])
                })
            ]),
            "policies": .object(game.policies.mapValues { p in
                .object([
                    "screen": .string(p.screen.rawValue),
                    "message": .string(p.message),
                    "audio": .string(p.audio.rawValue),
                    "timing": .string(p.timing.rawValue),
                    "delay": .double(p.delay),
                    "action": .string(p.action.rawValue),
                    "destination": p.destination.map { .string($0.uuidString) } ?? .null,
                    "fadeDuration": .double(p.fadeDuration),
                    "allowClapRestart": .bool(p.allowClapRestart),
                    "retryLimit": .int(p.retryLimit),
                    "exhaustedAction": .string(p.exhaustedAction.rawValue)
                ])
            })
        ]

        if let module {
            result["module"] = .object([
                "id": .string(module.id),
                "name": .string(module.name),
                "states": .array(module.states.map { .object(["id": .string($0.id), "name": .string($0.name)]) }),
                "events": .array(module.events.map { .object(["id": .string($0.id), "name": .string($0.name)]) }),
                "metrics": .array(module.metrics.map { .object(["id": .string($0.id), "name": .string($0.name)]) }),
                "slots": .array(module.slots.map { .object(["id": .string($0.id), "name": .string($0.name)]) })
            ])
        }

        if let set = page.difficultySet {
            result["difficulties"] = .object([
                "activeID": .string(set.activeID.uuidString),
                "versions": .array(set.versions.map {
                    .object(["id": .string($0.id.uuidString), "name": .string($0.name), "active": .bool($0.id == set.activeID)])
                })
            ])
        }

        if game.typeID == ClapGameModule.typeID, let config = try? game.settings.read(RhythmConfig.self) {
            let playersJSON: [JSONValue] = (0..<config.playerCount).map { idx in
                let part = config.players.indices.contains(idx) ? config.players[idx] : RhythmPlayerConfig()
                let resolved = (try? config.resolvedPlayer(at: idx)) ?? part
                return .object([
                    "player": .int(idx),
                    "label": .string(["A", "B", "C"].indices.contains(idx) ? ["A", "B", "C"][idx] : "\(idx + 1)"),
                    "joinBar": .int(part.joinBar),
                    "phraseText": .string(ScoreToken.text(resolved.phrase)),
                    "nextPhraseText": .string(ScoreToken.text(part.nextPhrase)),
                    "barCount": .int(resolved.phrase.count),
                    "repeatPhrase": .bool(part.repeatPhrase),
                    "repeatStartBar": .int(part.repeatStartBar),
                    "repeatEndBar": .int(part.repeatEndBar),
                    "repeatCount": .int(part.repeatCount),
                    "phraseSourcePlayer": part.phraseSourcePlayer.map(JSONValue.int) ?? .null
                ])
            }
            result["rhythmScore"] = .object([
                "playerCount": .int(config.playerCount),
                "bars": .int(config.bars),
                "bpm": .double(config.bpm),
                "beatsPerBar": .int(config.beatsPerBar),
                "firstBeat": .double(config.firstBeat),
                "offsetMS": .double(config.offsetMS),
                "windowMS": .double(config.windowMS),
                "inputOffsetMS": .double(config.inputOffsetMS),
                "maxMistakes": .int(config.maxMistakes),
                "victoryRule": .string(config.victoryRule.rawValue),
                "minimumAccuracy": .double(config.minimumAccuracy),
                "pointsPerHit": .int(config.pointsPerHit),
                "pointsPerMistake": .int(config.pointsPerMistake),
                "simultaneousStart": .bool(config.simultaneousStart),
                "cueLanguage": config.cueLanguage.map { .string($0.rawValue) } ?? .null,
                "melodyNoteCount": .int(config.melody.count),
                "tempoPoints": .array(config.tempoPoints.map { pt in
                    .object([
                        "beat": .double(pt.beat),
                        "bpm": .double(pt.bpm),
                        "rampToNext": .bool(pt.rampToNext)
                    ])
                }),
                "players": .array(playersJSON)
            ])
        }
        return .object(result)
    }

    // MARK: - Catalog

    static func listCatalog() -> JSONValue {
        let layouts = SlideLayout.allCases.map {
            JSONValue.object(["id": .string($0.rawValue), "englishName": .string($0.englishName)])
        }
        let shapes = StudioShape.allCases.map {
            JSONValue.object([
                "id": .string($0.rawValue),
                "englishName": .string($0.englishName),
                "defaultWidth": .double($0.size.width),
                "defaultHeight": .double($0.size.height)
            ])
        }
        let modules = GameRegistry.standard.modules.filter(\.availableToAuthors).map { module in
            JSONValue.object([
                "id": .string(module.id),
                "name": .string(module.name),
                "requiresMusic": .bool(module.requiresMusic),
                "templates": .array(module.templates.map {
                    .object([
                        "id": .string($0.id),
                        "name": .string($0.name),
                        "englishName": .string($0.englishName ?? $0.name),
                        "offersVisuals": .bool($0.offersVisuals)
                    ])
                })
            ])
        }
        let localTemplates = (try? SlideTemplateCatalog().entries())?.map { entry in
            JSONValue.object(["name": .string(entry.name), "path": .string(entry.url.path)])
        } ?? []
        let curatedFonts = [
            "PingFangSC-Regular", "PingFangSC-Medium", "PingFangSC-Semibold",
            "STSongti-SC-Black", "STSongti-SC-Bold", "HiraginoSans-W6",
            "AvenirNext-Regular", "AvenirNext-Medium", "AvenirNext-Bold",
            "Baskerville-Bold", "HelveticaNeue", "HelveticaNeue-Bold", "Georgia-Bold"
        ].filter { NSFont(name: $0, size: 24) != nil }

        return .object([
            "stageSize": .object(["width": .int(2560), "height": .int(800), "aspectRatio": .string("32:10")]),
            "slideLayouts": .array(layouts),
            "shapes": .array(shapes),
            "transitions": .array(TransitionKind.allCases.map { .string($0.rawValue) }),
            "transitionDirections": .array(TransitionDirection.allCases.map { .string($0.rawValue) }),
            "transitionEasings": .array(TransitionEasing.allCases.map { .string($0.rawValue) }),
            "motions": .array(Motion.allCases.map { .string($0.rawValue) }),
            "arrangements": .array(MultiLayerArrangement.allCases.map { .string(String(describing: $0)) }),
            "visualizerStyles": .array(VisualizerStyle.allCases.map { .string($0.rawValue) }),
            "gameModules": .array(modules),
            "localTemplates": .array(localTemplates),
            "layoutPresets": .array(AgentMacros.presetNames.map(JSONValue.string)),
            "recommendedFonts": .array(curatedFonts.map(JSONValue.string))
        ])
    }

    // MARK: - Deterministic 32:10 Layout Analyzer

    static func analyzeSlideLayout(project: StageProject, pageID: UUID, assets: StudioAssets,
                                   guides: StageGuideSettings = StageGuideSettings()) throws -> JSONValue {
        guard let loc = project.locate(pageID) else {
            throw AgentError.notFound(L("找不到指定页面。", "Slide not found."))
        }
        let rawPage = project[loc]
        let page = project.resolvedPage(rawPage)
        let allPages = project.pages
        let idx = allPages.firstIndex(where: { $0.id == pageID }) ?? 0
        let prevKeys = idx > 0 ? Set(allPages[idx - 1].layers.compactMap(\.magicKey)) : []
        let nextKeys = idx + 1 < allPages.count ? Set(allPages[idx + 1].layers.compactMap(\.magicKey)) : []

        let safe5 = CGRect(x: 128, y: 40, width: 2304, height: 720)
        let safe10 = CGRect(x: 256, y: 80, width: 2048, height: 640)
        let stage = StageRenderer.nativeRect
        let bgColor = StageRenderer.color(page.background)

        var findings: [JSONValue] = []
        func addFinding(severity: String, code: String, layer: StageLayer? = nil, message: String) {
            var item: [String: JSONValue] = [
                "severity": .string(severity),
                "code": .string(code),
                "message": .string(message)
            ]
            if let layer {
                item["layerID"] = .string(layer.id.uuidString)
                item["layerName"] = .string(layer.name)
            }
            findings.append(.object(item))
        }

        let visibleTextLayers = rawPage.layers.filter { $0.kind == .text && !$0.hidden }
        for layer in rawPage.layers where !layer.hidden && !layer.kind.isAudio {
            let rect = CanvasGeometry.extent(layer.transform)
            if !stage.intersects(rect) {
                addFinding(severity: "error", code: "OFF_STAGE", layer: layer,
                           message: L("图层完全位于 2560×800 舞台画布之外。", "Layer is completely outside the 2560×800 stage."))
            } else if rect.minX < -1 || rect.minY < -1 || rect.maxX > stage.width + 1 || rect.maxY > stage.height + 1 {
                if layer.kind == .text {
                    addFinding(severity: "warning", code: "TEXT_OUT_OF_BOUNDS", layer: layer,
                               message: L("文字框超出舞台边界，可能被观众屏裁切。", "Text layer extends past stage boundaries and may be clipped."))
                }
            }
            if layer.kind == .text {
                if !safe5.contains(rect.insetBy(dx: 1, dy: 1)) {
                    addFinding(severity: "warning", code: "SAFE_AREA_5", layer: layer,
                               message: L("文字超出 5% 舞台安全区（128..2432, 40..760）。", "Text extends outside the 5% safe zone (128..2432, 40..760)."))
                } else if guides.safeArea10 && !safe10.contains(rect.insetBy(dx: 1, dy: 1)) {
                    addFinding(severity: "info", code: "SAFE_AREA_10", layer: layer,
                               message: L("文字超出 10% 字幕安全区。", "Text extends outside the 10% subtitle safe zone."))
                }
                if guides.edgeMask.hasAny {
                    let masked = CGRect(
                        x: stage.width * guides.edgeMask.left / 100,
                        y: stage.height * guides.edgeMask.top / 100,
                        width: stage.width * (100 - guides.edgeMask.left - guides.edgeMask.right) / 100,
                        height: stage.height * (100 - guides.edgeMask.top - guides.edgeMask.bottom) / 100
                    )
                    if !masked.contains(rect.insetBy(dx: 1, dy: 1)) {
                        addFinding(severity: "warning", code: "VENUE_MASK", layer: layer,
                                   message: L("文字进入当前场地边缘遮挡框。", "Text intrudes into the active venue edge mask."))
                    }
                }
                if layer.fontSize < 28 {
                    addFinding(severity: "warning", code: "FONT_TOO_SMALL", layer: layer,
                               message: L("字号 \(Int(layer.fontSize))pt 偏小，剧场远距阅读建议 ≥ 28pt。",
                                          "Font size \(Int(layer.fontSize))pt is small for stage viewing (recommend ≥ 28pt)."))
                }
                if layer.textDetails?.autoHeight == false {
                    let needed = StageTextLayout.height(layer, width: max(1, layer.transform.width))
                    if needed > layer.transform.height + 2 {
                        addFinding(severity: "warning", code: "TEXT_OVERFLOW", layer: layer,
                                   message: L("文本框高度（\(Int(layer.transform.height))）小于实测排版高度（\(Int(needed))），文字可能截断。",
                                              "Text box height (\(Int(layer.transform.height))) is smaller than measured layout height (\(Int(needed)))."))
                    }
                }
                let fgColor = StageRenderer.color(layer.color)
                let contrast = wcagContrast(fgColor, bgColor)
                let minContrast = layer.fontSize >= 72 ? 3.0 : 4.5
                if contrast < minContrast {
                    addFinding(severity: "warning", code: "LOW_CONTRAST", layer: layer,
                               message: String(format: L("对比度 %.2f:1（文字色 %@，背景 %@）偏低（建议 ≥ %.1f:1）。",
                                                         "Contrast %.2f:1 between %@ and background %@ is low (aim for ≥ %.1f:1)."),
                                               contrast, layer.color, page.background, minContrast))
                }
            }
            if let key = layer.magicKey, !key.isEmpty {
                let pairedPrev = page.transition == .magicMove && prevKeys.contains(key)
                let pairedNext = (idx + 1 < allPages.count && allPages[idx + 1].transition == .magicMove && nextKeys.contains(key))
                if !pairedPrev && !pairedNext {
                    addFinding(severity: "info", code: "UNPAIRED_MAGIC_KEY", layer: layer,
                               message: L("magicKey “\(key)” 未与相邻页面的神奇移动配对。",
                                          "magicKey “\(key)” is not paired with a Magic Move on an adjacent slide."))
                }
            }
        }

        // Check visible text-to-text overlaps using actual line rects when available.
        for i in 0..<visibleTextLayers.count {
            for j in (i + 1)..<visibleTextLayers.count {
                let a = visibleTextLayers[i], b = visibleTextLayers[j]
                let ra = CanvasGeometry.extent(a.transform)
                let rb = CanvasGeometry.extent(b.transform)
                let intersection = ra.intersection(rb)
                if !intersection.isNull && intersection.width > 8 && intersection.height > 8 {
                    let linesA = StageTextLayout.lineRects(a, size: a.transform.rect.size).map {
                        $0.offsetBy(dx: a.transform.rect.minX, dy: a.transform.rect.minY)
                    }
                    let linesB = StageTextLayout.lineRects(b, size: b.transform.rect.size).map {
                        $0.offsetBy(dx: b.transform.rect.minX, dy: b.transform.rect.minY)
                    }
                    let lineOverlap = linesA.contains { la in
                        linesB.contains { lb in
                            let hit = la.intersection(lb)
                            return !hit.isNull && hit.width > 6 && hit.height > 6
                        }
                    }
                    if lineOverlap {
                        addFinding(severity: "warning", code: "TEXT_OVERLAP", layer: b,
                                   message: L("文字图层「\(a.name)」与「\(b.name)」实际文字行重叠。",
                                              "Text lines overlap between “\(a.name)” and “\(b.name)”."))
                    }
                }
            }
        }

        let errors = findings.filter { $0.objectValue?.string("severity") == "error" }.count
        let warnings = findings.filter { $0.objectValue?.string("severity") == "warning" }.count
        return .object([
            "slideID": .string(pageID.uuidString),
            "slideName": .string(rawPage.name),
            "errorCount": .int(errors),
            "warningCount": .int(warnings),
            "findingCount": .int(findings.count),
            "findings": .array(findings)
        ])
    }

    static func wcagContrast(_ a: NSColor, _ b: NSColor) -> Double {
        func luminance(_ color: NSColor) -> Double {
            guard let rgb = color.usingColorSpace(.sRGB) else { return 0 }
            func channel(_ c: CGFloat) -> Double {
                let v = max(0, min(1, Double(c)))
                return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * channel(rgb.redComponent) + 0.7152 * channel(rgb.greenComponent) + 0.0722 * channel(rgb.blueComponent)
        }
        let l1 = luminance(a), l2 = luminance(b)
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    // MARK: - Preflight & Beat Analysis

    static func runPreflight(project: StageProject, assets: StudioAssets) -> JSONValue {
        let report = PreflightReport.inspect(project, assets: assets, devices: DeviceSnapshot())
        let issues: [JSONValue] = report.documentIssues.map { issue in
            .object([
                "blocking": .bool(issue.blocking),
                "pageID": issue.pageID.map { .string($0.uuidString) } ?? .null,
                "location": issue.pageID.flatMap { report.locations[$0] }.map(JSONValue.string) ?? .null,
                "message": .string(issue.message)
            ])
        }
        return .object([
            "slideCount": .int(project.pages.count),
            "assetCount": .int(report.mediaCount),
            "blockingCount": .int(report.documentIssues.filter(\.blocking).count),
            "warningCount": .int(report.documentIssues.filter { !$0.blocking }.count),
            "issues": .array(issues)
        ])
    }

    static func analyzeAudioBeat(project: StageProject, pageID: UUID, assets: StudioAssets) throws -> JSONValue {
        guard let loc = project.locate(pageID) else {
            throw AgentError.notFound(L("找不到指定页面。", "Slide not found."))
        }
        let page = project[loc]
        guard let music = page.musicLayer, let assetID = music.assetID, let url = assets.url(assetID) else {
            throw AgentError.notFound(L("当前页面没有可分析的音乐图层。", "This slide has no music track to analyze."))
        }
        let result: BeatAnalysisResult
        do { result = try BeatAnalyzer.analyze(url: url) }
        catch { throw AgentError.io(L("节拍分析失败：\(error.localizedDescription)", "Beat analysis failed: \(error.localizedDescription)")) }
        let issueText: String? = result.issue.map {
            switch $0 {
            case .tooShort: return "tooShort"
            case .silent: return "silent"
            case .irregular: return "irregular"
            }
        }
        return .object([
            "slideID": .string(pageID.uuidString),
            "trackName": .string(music.name),
            "duration": .double(result.duration),
            "analyzedDuration": .double(result.analyzedDuration),
            "issue": issueText.map(JSONValue.string) ?? .null,
            "candidates": .array(result.candidates.map { c in
                .object([
                    "bpm": .double(c.bpm),
                    "firstBeat": .double(c.firstBeat),
                    "confidence": .double(c.confidence),
                    "matchedBeats": .int(c.matchedBeats),
                    "totalBeats": .int(c.totalBeats)
                ])
            })
        ])
    }
}
