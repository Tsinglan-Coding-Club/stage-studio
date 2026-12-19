import Foundation

// 保持校验和解码抛出的原始诊断不变。仅在向用户显示时翻译本类型已知的错误。
extension RhythmError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .invalid(let message):
            guard StudioLanguage.isEnglish else { return message }
            switch message {
            case "音乐拍位分数无效": return "Invalid beat fraction."
            case "排练循环参数无效": return "Check the rehearsal loop settings."
            case "正式段模拟起点须为1至4096小节": return "The round must start between bars 1 and 4096 in the simulation."
            case "排练选段必须位于原曲零秒之后": return "The rehearsal range must start at or after the beginning of the track."
            case "排练循环过短": return "The rehearsal loop is too short."
            case "复制起音须选择完整小节": return "Select whole bars to copy onsets."
            case "起音无法用当前常规音符与附点表示": return "These onsets cannot be written with the available note values and dots."
            case "谱面间隔无法表示": return "The available note values cannot represent this gap."
            case "乐句复用参数无效": return "Check the phrase repeat settings."
            case "乐句音符数量无效": return "Check the number of notes in the phrase."
            case "复用范围超出乐句": return "The repeat range extends past the phrase."
            case "玩家编号无效": return "Invalid player number."
            case "共享乐句关联形成循环": return "The shared phrase links form a cycle."
            case "共享乐句引用了不存在的玩家": return "The player linked to this phrase is missing."
            case "共享乐句不能引用自身或形成循环": return "A shared phrase cannot link to itself or form a cycle."
            case "最多三名玩家": return "Up to three players are supported."
            case "请选择另一位已保存的玩家作为乐句来源": return "Choose another saved player as the phrase source."
            case "这些玩家已共用同一乐句，不能形成自引用": return "These players already share a phrase. Linking them would create a cycle."
            case "游戏参数无效": return "Check the game settings."
            case "音轨必须包含首拍": return "The first beat must fall within the track."
            case "旋律或定位点过多": return "There are too many melody notes or waveform markers."
            case "旋律音符无效": return "Invalid melody note."
            case "波形定位点须单调递增": return "Waveform markers must increase in both time and beat position."
            case "排练选段超出音乐结尾": return "The rehearsal range extends past the end of the track."
            case "加入小节须从1开始": return "Entry bars start at 1."
            case "谱面音符过多": return "The score has too many notes."
            case "空谱面小节": return "The score contains an empty bar."
            case "音符无效": return "Invalid note."
            case "延音线音高须相同": return "Tied notes must have the same pitch."
            case "小节时值未填满": return "Each bar must contain exactly the required number of beats."
            case "复用接点的延音线音高须相同": return "Notes tied across a repeat must have the same pitch."
            case "选段或分谱起点超出范围": return "The selection or part start is out of range."
            case "排练选段音符过多": return "The rehearsal range contains too many notes."
            case "速度或首拍无效": return "Check the tempo and first beat."
            case "变速图须从零拍开始": return "The tempo map must start at beat 0."
            case "变速点须递增且速度在1–600之间": return "Tempo changes must be in ascending beat order, with tempos from 1 to 600 BPM."
            case "谱面集合过大": return "The score exceeds the size limit."
            case "接续乐句过长": return "The next phrase is too long."
            case "接续乐句音符过多": return "The next phrase has too many notes."
            case "谱面小节过多": return "The score has too many bars."
            case "估速选段无效": return "Choose a valid range for tempo estimation."
            case "拍掌时间必须有限": return "Clap time must be a finite value within 24 hours."
            case "校准参数无效": return "Check the calibration settings."
            default: return message
            }
        }
    }
}
