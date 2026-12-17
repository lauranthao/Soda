import SwiftUI

/// Full disclaimer text. Bump `version` whenever the terms change in substance:
/// every user is asked to accept again on next launch.
enum Disclaimer {
    static let version = 6
    static let acceptedVersionKey = "disclaimer.acceptedVersion"

    struct Clause: Identifiable {
        let id: Int
        let title: String
        let body: String
    }

    static let summary = "使用 HAo Music 前，请仔细阅读以下条款。点按“同意并继续”即表示你已阅读、理解并接受全部内容。"

    static let clauses: [Clause] = [
        Clause(id: 1, title: "软件性质",
               body: "HAo Music 是开源的非官方第三方音乐客户端，与网易云音乐、QQ 音乐及其关联公司均无隶属、合作、授权或背书关系。上述名称与商标归各自权利人所有，仅用于说明兼容的服务。"),
        Clause(id: 2, title: "内容与版权",
               body: "HAo Music 不存储、上传或分发任何音频内容。歌曲、歌词、封面、评论等均由你登录的音乐平台实时提供，版权归原权利人所有。请支持正版音乐，通过平台会员获取相应权益。"),
        Clause(id: 3, title: "第三方音源",
               body: "当前平台无法播放某首歌时，HAo Music 会通过内置音源在本机直连第三方解析服务，匹配同一首歌播放。解析服务来自第三方，不由 HAo Music 提供或控制，其可用性、准确性与合法性均无法保证，请自行判断，并遵守所在地法律法规。解析不到时，歌曲将保持无法播放。"),
        Clause(id: 4, title: "账号风险",
               body: "HAo Music 通过非官方接口访问平台服务，可能不符合相关平台的用户协议。由此可能导致登录失效、功能受限，甚至账号被限制或封禁，相关风险由你自行承担。请勿用于批量、自动化或其他异常访问。"),
        Clause(id: 5, title: "数据与隐私",
               body: "HAo Music 不设服务器，不收集个人信息或使用数据。登录凭证仅保存在本机钥匙串中，只用于向对应平台发送请求。检查更新时会访问 GitHub。"),
        Clause(id: 6, title: "下载与缓存",
               body: "下载和缓存的内容仅供你个人离线收听。你可以把已下载的歌曲导出为文件供个人使用，但不得传播、分享给他人或用于商业用途。会员到期或版权变更后，请删除相应内容。"),
        Clause(id: 7, title: "用途与许可",
               body: "本项目以个人学习、研究与交流为目的开发。请勿将本软件用于违反法律法规或侵犯他人合法权益的用途；通过本软件获取的音频、歌词、封面等内容不得用于商业用途或二次传播。本软件以 GNU AGPL v3.0 许可证发布，使用、修改与分发须遵守该许可证。"),
        Clause(id: 8, title: "无担保与责任限制",
               body: "本软件按“现状”提供，不保证持续可用、没有错误或适合特定用途。在法律允许的范围内，开发者不对因使用或无法使用本软件造成的任何直接或间接损失承担责任，包括但不限于账号封禁、数据丢失或设备问题。"),
        Clause(id: 9, title: "权利通知",
               body: "如果你认为本项目侵犯了你的合法权益，请通过 GitHub Issues 联系开发者，核实后将及时处理。"),
        Clause(id: 10, title: "条款变更",
               body: "本声明可能随版本更新而修订，修订后会再次请求你确认。如不同意本声明的任何内容，请停止使用并删除本软件。"),
    ]
}

/// Disclaimer page. With `onAgree` it is the first-launch gate; without it
/// it is a read-only page with a close button.
struct DisclaimerView: View {
    var onAgree: (() -> Void)? = nil
    var onDecline: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var showsDeclineNotice = false

    private var isGate: Bool { onAgree != nil }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.component) {
                    VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                        Image(systemName: "exclamationmark.shield")
                            .font(.system(size: 28, weight: .medium))
                            .foregroundStyle(Theme.accentText)
                            .accessibilityHidden(true)
                        Text("免责声明")
                            .font(Theme.Typography.pageTitle)
                            .accessibilityAddTraits(.isHeader)
                        Text(Disclaimer.summary)
                            .font(Theme.Typography.secondary)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(Disclaimer.clauses) { clause in
                        VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                            Text("\(clause.id). \(clause.title)")
                                .font(Theme.Typography.cardTitle)
                            Text(clause.body)
                                .font(Theme.Typography.secondary)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(Theme.Layout.contentInset)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider()
            footer
                .padding(.horizontal, Theme.Layout.contentInset)
                .padding(.vertical, Theme.Spacing.component)
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 600)
        #endif
        .interactiveDismissDisabled(isGate)
        .alert("需要同意免责声明", isPresented: $showsDeclineNotice) {
            Button("返回阅读", role: .cancel) {}
        } message: {
            Text("同意后才能使用 HAo Music。如不同意，请关闭并删除本应用。")
        }
    }

    @ViewBuilder
    private var footer: some View {
        if let onAgree {
            VStack(spacing: Theme.Spacing.small) {
                Button(action: onAgree) {
                    Text("同意并继续")
                        .font(Theme.Typography.secondary.weight(.semibold))
                        .foregroundStyle(Theme.onAccent)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(Theme.accentGradient, in: Capsule())
                }
                .buttonStyle(.pressable)
                Button("不同意") {
                    if let onDecline { onDecline() } else { showsDeclineNotice = true }
                }
                .buttonStyle(.plain)
                .font(Theme.Typography.secondary)
                .foregroundStyle(.secondary)
            }
        } else {
            Button {
                dismiss()
            } label: {
                Text("关闭")
                    .font(Theme.Typography.secondary.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
            }
            .buttonStyle(.bordered)
        }
    }
}
