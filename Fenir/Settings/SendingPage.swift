import SwiftUI

/// What Send does while a bot is still working.
struct SendingPage: View {
    let model: AppModel

    var body: some View {
        SettingsPage(title: "Default send action") {
            Text("What a message does that you send while your bot is still working.").aside().padding(.bottom, 8)
            ForEach(Sending.allCases, id: \.self) { one in
                let isPicked = one == model.household.usualWay
                Button { model.household.usualWay = one } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(one.name).font(.fenir(isPicked ? .strong : .text, 17)).foregroundStyle(Color.ink)
                            Text(one.does).font(.fenir(.text, 15)).foregroundStyle(Color.quiet)
                        }
                        Spacer(minLength: 12)
                        if isPicked { Image(systemName: "checkmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.turn) }
                    }
                    .frame(minHeight: 60).contentShape(.rect)
                }
                .buttonStyle(Press())
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(isPicked ? .isSelected : [])
            }
            Text("To send just one another way, hold the Send button while the bot works.").aside().padding(.top, 8)
        }
    }
}
