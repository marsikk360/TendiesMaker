import SwiftUI
import UIKit

/// Полноэкранный предпросмотр как на настоящем iPhone (по образцу CAPlayground).
/// Сам айфон (корпус, шторка, жесты, AOD) живёт в `PhoneSimulator` — им же пользуется лента «Смотреть».
/// Состояние редактора (`project.state`) предпросмотр не трогает: у него своё.
struct PreviewView: View {
    @ObservedObject var project: Project
    @Environment(\.dismiss) private var dismiss
    @StateObject private var phone = PhoneController()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 0) {
                header
                    .frame(height: 44)
                PhoneSimulator(phone: phone, layers: project.layers, background: project.background,
                               canvasSize: project.canvasSize, transitionDuration: project.transitionDuration)
                hint
                    .frame(height: 40)
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(true)
        .onAppear { project.stopTour() }
        .onDisappear {
            phone.stopTour()
            project.stopTour()
        }
    }

    // MARK: Верхняя панель и подсказка

    private var header: some View {
        HStack {
            Button {
                phone.stopTour()
                dismiss()
            } label: {
                roundIcon("xmark")
            }
            .accessibilityLabel("Закрыть")

            Spacer()

            Button {
                if phone.touring {
                    phone.stopTour()
                } else {
                    phone.playTour(transition: project.transitionDuration)
                }
            } label: {
                roundIcon(phone.touring ? "stop.fill" : "play.fill")
            }
            .accessibilityLabel(phone.touring ? "Стоп" : "Показать все переходы")
        }
        .padding(.horizontal, 16)
    }

    private var hintText: String {
        switch phone.current {
        case .locked: return "Свайп вверх — разблокировать\nКнопка сбоку корпуса — AOD"
        case .unlock: return "Потяни вниз от верхнего края — шторка экрана блокировки\nКнопка сбоку корпуса — AOD"
        case .sleep: return "Тап по экрану или кнопка сбоку — выйти из AOD"
        }
    }

    private func roundIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 15, weight: .semibold))
            .foregroundColor(.white)
            .frame(width: 36, height: 36)
            .background(Circle().fill(Color.white.opacity(0.14)))
    }

    private var hint: some View {
        Text(hintText)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 20)
    }
}
