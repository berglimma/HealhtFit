import Combine
import StoreKit
import SwiftUI

/// Paywall com planos mensais e anuais (desconto no anual). Usar via sheet ou navigation.
struct PaywallView: View {
    @EnvironmentObject private var subscriptions: SubscriptionService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var highlight: AppFeature?
    var title: String = "Desbloqueie o HealthFit"
    var onPurchaseSuccess: (() -> Void)?

    @State private var selectedTier: PlanTier = .complete
    @State private var billingPeriod: SubscriptionBillingPeriod = .yearly
    @State private var showManage = false
    @State private var showCourtesyRedeem = false
    @State private var allowsCourtesyRedeem = AppDistribution.allowsCourtesyVoucherRedeem

    private let plans: [PlanMarketingCopy] = PlanTier.allCases
        .filter(\.isPaid)
        .map(PlanMarketingCopy.init)

    private var selectedIsActive: Bool {
        subscriptions.isActive(tier: selectedTier, period: billingPeriod)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    header
                    if let highlight {
                        lockedFeatureBanner(highlight)
                    }
                    billingPeriodPicker
                    if subscriptions.isConfigured && !subscriptions.areStoreProductsAvailable {
                        storeProductsUnavailableBanner
                    }
                    plansStack
                    if let message = subscriptions.lastErrorMessage, !message.isEmpty {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .multilineTextAlignment(.center)
                    }
                    purchaseButton
                    secondaryActions
                    SubscriptionLegalLinksView()
                    subscriptionDisclosure
                }
                .padding(DeviceLayout.adaptivePadding(for: horizontalSizeClass))
                .adaptiveContentWidth()
            }
            .background(AppTheme.background)
            .navigationTitle("Assinaturas")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fechar") { dismiss() }
                }
            }
            .task {
                AppAnalytics.paywallView(feature: highlight?.rawValue)
                await AppDistribution.refreshEnvironment()
                allowsCourtesyRedeem = AppDistribution.allowsCourtesyVoucherRedeem
                await subscriptions.refresh()
                if subscriptions.currentTier.isPaid {
                    selectedTier = max(selectedTier, subscriptions.currentTier)
                }
                if let period = subscriptions.activeBillingPeriod {
                    billingPeriod = period
                }
            }
            .manageSubscriptionsSheet(isPresented: $showManage)
            .sheet(isPresented: $showCourtesyRedeem) {
                CourtesyRedeemSheet()
                    .environmentObject(subscriptions)
            }
        }
    }

    private var header: some View {
        VStack(spacing: 10) {
            Image(systemName: "crown.fill")
                .font(.system(size: 36))
                .foregroundStyle(AppTheme.accentSecondary)
            Text(title)
                .font(.title2.bold())
                .foregroundStyle(AppTheme.textPrimary)
                .multilineTextAlignment(.center)
            Text("Escolha o plano ideal. No anual você economiza \(SubscriptionBillingPeriod.yearlyDiscountPercent)%.")
                .font(.subheadline)
                .foregroundStyle(AppTheme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 8)
    }

    private var storeProductsUnavailableBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(AppTheme.accent)
            Text("Os planos pagos ainda estão sendo ativados na App Store. O app funciona gratuitamente — assine quando os preços aparecerem aqui.")
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.cornerRadius))
    }

    private var billingPeriodPicker: some View {
        VStack(spacing: 8) {
            Picker("Cobrança", selection: $billingPeriod) {
                ForEach(SubscriptionBillingPeriod.allCases) { period in
                    Text(period.displayName).tag(period)
                }
            }
            .pickerStyle(.segmented)

            if billingPeriod == .yearly {
                Text(subscriptions.savingsBadge())
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AppTheme.accentSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(AppTheme.accentSecondary.opacity(0.18))
                    .clipShape(Capsule())
            }
        }
    }

    private func lockedFeatureBanner(_ feature: AppFeature) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lock.fill")
                .foregroundStyle(AppTheme.accent)
            VStack(alignment: .leading, spacing: 4) {
                Text(feature.displayName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Text("Disponível a partir do plano \(FeatureGate.minimumPlan(for: feature).displayName).")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding()
        .background(AppTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.cornerRadius))
    }

    private var plansStack: some View {
        VStack(spacing: 12) {
            ForEach(plans) { plan in
                planCard(plan)
            }
        }
    }

    private func planCard(_ plan: PlanMarketingCopy) -> some View {
        let isSelected = selectedTier == plan.tier
        let isCurrent = subscriptions.isActive(tier: plan.tier, period: billingPeriod)

        return Button {
            selectedTier = plan.tier
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text(plan.tier.displayName)
                                .font(.headline)
                                .foregroundStyle(isSelected ? AppTheme.accent : AppTheme.textPrimary)
                            if plan.isFeatured {
                                Text("Mais popular")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(AppTheme.accentSecondary.opacity(0.25))
                                    .foregroundStyle(AppTheme.accentSecondary)
                                    .clipShape(Capsule())
                            }
                            if billingPeriod == .yearly {
                                Text("-\(SubscriptionBillingPeriod.yearlyDiscountPercent)%")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.green.opacity(0.2))
                                    .foregroundStyle(.green)
                                    .clipShape(Capsule())
                            }
                            if isCurrent {
                                Text(subscriptions.isCourtesyActive && subscriptions.courtesyGrant?.plan == plan.tier
                                     ? "Cortesia"
                                     : "Atual")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.green.opacity(0.2))
                                    .foregroundStyle(.green)
                                    .clipShape(Capsule())
                            }
                        }
                        Text(plan.tier.tagline)
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(subscriptions.displayPriceHeadline(for: plan.tier, period: billingPeriod))
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(AppTheme.textPrimary)
                        if let subtitle = subscriptions.displayPriceSubtitle(for: plan.tier, period: billingPeriod) {
                            Text(subtitle)
                                .font(.caption2)
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                    }
                }

                ForEach(plan.bulletPoints, id: \.self) { line in
                    Label(line, systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? AppTheme.accent.opacity(0.12) : AppTheme.cardBackground)
            .overlay(
                RoundedRectangle(cornerRadius: AppTheme.cornerRadius)
                    .stroke(isSelected ? AppTheme.accent : Color.clear, lineWidth: 2)
            )
            .clipShape(RoundedRectangle(cornerRadius: AppTheme.cornerRadius))
        }
        .buttonStyle(.plain)
    }

    private var canPurchaseSelectedPlan: Bool {
        subscriptions.isProductAvailable(tier: selectedTier, period: billingPeriod)
    }

    private var purchaseButton: some View {
        Button {
            Task {
                let ok = await subscriptions.purchase(tier: selectedTier, period: billingPeriod)
                if ok {
                    onPurchaseSuccess?()
                    dismiss()
                }
            }
        } label: {
            if subscriptions.purchaseInProgress {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            } else if selectedIsActive {
                Text("Plano já ativo")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            } else if canPurchaseSelectedPlan {
                Text("Assinar \(selectedTier.displayName) \(billingPeriod.displayName.lowercased()) — \(subscriptions.displayPrice(for: selectedTier, period: billingPeriod))")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            } else {
                Text("Plano indisponível na App Store")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            }
        }
        .buttonStyle(PrimaryButtonStyle(isEnabled: canPurchaseSelectedPlan && !selectedIsActive))
        .disabled(subscriptions.purchaseInProgress || selectedIsActive || !canPurchaseSelectedPlan)
    }

    private var subscriptionDisclosure: some View {
        let billedPrice = subscriptions.displayPrice(for: selectedTier, period: billingPeriod)
        let lengthLabel = billingPeriod == .yearly ? "1 ano" : "1 mês"
        return VStack(alignment: .leading, spacing: 8) {
            Text("Assinatura com renovação automática")
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.textPrimary)
                .frame(maxWidth: .infinity, alignment: .center)
            Text("\(selectedTier.displayName) · \(lengthLabel) · \(billedPrice)")
                .font(.caption.weight(.medium))
                .foregroundStyle(AppTheme.textPrimary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
            Text("""
            O pagamento será cobrado na Conta Apple ao confirmar a compra. A assinatura renova automaticamente, a menos que a renovação automática seja desativada pelo menos 24 horas antes do fim do período vigente. A Conta Apple será cobrada pela renovação nas 24 horas anteriores ao fim do período. Você pode gerenciar e cancelar em Ajustes → [seu nome] → Assinaturas.
            """)
                .font(.caption2)
                .foregroundStyle(AppTheme.textSecondary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 4)
    }

    private var secondaryActions: some View {
        VStack(spacing: 10) {
            Button("Restaurar compras") {
                Task { await subscriptions.restore() }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(AppTheme.accent)

            Button("Resgatar código da App Store") {
                Task { await subscriptions.presentOfferCodeRedeemSheet() }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(AppTheme.accent)

            if allowsCourtesyRedeem {
                Button("Tenho um código de cortesia (TestFlight)") {
                    showCourtesyRedeem = true
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.accent)
            }

            Button("Gerenciar assinatura") {
                showManage = true
            }
            .font(.subheadline)
            .foregroundStyle(AppTheme.textSecondary)
        }
    }
}

// MARK: - Tela “Meu plano” (Perfil)

struct SubscriptionPlanView: View {
    @EnvironmentObject private var subscriptions: SubscriptionService
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var showPaywall = false
    @State private var showManage = false
    @State private var showCourtesyRedeem = false
    @State private var allowsCourtesyRedeem = AppDistribution.allowsCourtesyVoucherRedeem

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                currentPlanCard
                comparisonSection
                actions
            }
            .padding(DeviceLayout.adaptivePadding(for: horizontalSizeClass))
            .adaptiveContentWidth()
        }
        .background(AppTheme.background)
        .navigationTitle("Meu plano")
        .navigationBarTitleDisplayMode(.large)
        .task {
            await AppDistribution.refreshEnvironment()
            allowsCourtesyRedeem = AppDistribution.allowsCourtesyVoucherRedeem
            await subscriptions.refresh()
        }
        .sheet(isPresented: $showPaywall) {
            PaywallView()
                .environmentObject(subscriptions)
        }
        .sheet(isPresented: $showCourtesyRedeem) {
            CourtesyRedeemSheet()
                .environmentObject(subscriptions)
        }
        .manageSubscriptionsSheet(isPresented: $showManage)
    }

    private var currentPlanCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Plano atual", systemImage: "crown.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.accentSecondary)
            Text(subscriptions.currentTier.displayName)
                .font(.title.bold())
                .foregroundStyle(AppTheme.textPrimary)
            Text(subscriptions.currentTier.tagline)
                .font(.subheadline)
                .foregroundStyle(AppTheme.textSecondary)
            if let grant = subscriptions.courtesyGrant, grant.isActive {
                Text("Cortesia \(grant.plan.displayName) até \(grant.expirationDateText). Sem renovação automática.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.accent)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(AppTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.cornerRadius))
    }

    private var comparisonSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Comparativo")
                .font(.headline)
                .foregroundStyle(AppTheme.textPrimary)
            Text("Anual com \(SubscriptionBillingPeriod.yearlyDiscountPercent)% de desconto")
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)
            ForEach(PlanTier.allCases.filter(\.isPaid), id: \.self) { tier in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tier.displayName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text(tier.tagline)
                            .font(.caption2)
                            .foregroundStyle(AppTheme.textSecondary)
                            .lineLimit(2)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(subscriptions.displayPrice(for: tier, period: .monthly))
                            .font(.caption.weight(.bold))
                            .foregroundStyle(AppTheme.accent)
                        Text(subscriptions.displayPrice(for: tier, period: .yearly))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.green)
                    }
                }
                .padding(.vertical, 6)
            }
        }
        .padding()
        .background(AppTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.cornerRadius))
    }

    private var actions: some View {
        VStack(spacing: 12) {
            Button {
                showPaywall = true
            } label: {
                Label(
                    subscriptions.isSubscribed ? "Mudar de plano" : "Ver planos e assinar",
                    systemImage: "arrow.up.circle.fill"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButtonStyle())

            Button("Restaurar compras") {
                Task { await subscriptions.restore() }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(AppTheme.accent)

            Button("Resgatar código da App Store") {
                Task { await subscriptions.presentOfferCodeRedeemSheet() }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(AppTheme.accent)

            if allowsCourtesyRedeem {
                Button("Tenho um código de cortesia (TestFlight)") {
                    showCourtesyRedeem = true
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.accent)
            }

            Button("Gerenciar na App Store") {
                showManage = true
            }
            .font(.subheadline)
            .foregroundStyle(AppTheme.textSecondary)

            if let message = subscriptions.lastErrorMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }

            SubscriptionLegalLinksView()
                .padding(.top, 8)

            Text("""
            O pagamento será cobrado na Conta Apple ao confirmar a compra. A assinatura renova automaticamente, a menos que a renovação automática seja desativada pelo menos 24 horas antes do fim do período vigente. Gerencie ou cancele em Ajustes → [seu nome] → Assinaturas.
            """)
                .font(.caption2)
                .foregroundStyle(AppTheme.textSecondary)
                .multilineTextAlignment(.center)
        }
    }
}

/// Links https públicos exigidos pela guideline 3.1.2 (EULA + privacidade).
struct SubscriptionLegalLinksView: View {
    private static let appleStandardEULA = URL(
        string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/"
    )!

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                Link("Privacy Policy", destination: AppLegalConfiguration.privacyPolicyURL)
                Text("·")
                    .foregroundStyle(AppTheme.textSecondary)
                Link("Terms of Use (EULA)", destination: Self.appleStandardEULA)
            }
            Link("Termos do HealthFit", destination: AppLegalConfiguration.termsOfUseURL)
        }
        .font(.caption.weight(.semibold))
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }
}

// MARK: - Locks por plano

/// Bloqueia uma tela inteira: desfoca o conteúdo e oferece o upgrade.
struct RequiresSubscriptionModifier: ViewModifier {
    @EnvironmentObject private var subscriptions: SubscriptionService
    let feature: AppFeature
    @State private var showPaywall = false

    private var isLocked: Bool { !subscriptions.canAccess(feature) }

    func body(content: Content) -> some View {
        content
            .disabled(isLocked)
            // O conteúdo real fica visível mas ilegível: mostra o valor sem entregar.
            .blur(radius: isLocked ? 14 : 0)
            .overlay {
                if isLocked {
                    PlanLockedCurtain(feature: feature) { showPaywall = true }
                }
            }
            .sheet(isPresented: $showPaywall) {
                PaywallView(highlight: feature)
                    .environmentObject(subscriptions)
            }
    }
}

extension View {
    func requiresSubscription(_ feature: AppFeature) -> some View {
        modifier(RequiresSubscriptionModifier(feature: feature))
    }
}

/// Cortina de bloqueio com o plano necessário e o botão de upgrade.
struct PlanLockedCurtain: View {
    let feature: AppFeature
    var onUpgrade: () -> Void

    private var requiredPlan: PlanTier { FeatureGate.minimumPlan(for: feature) }

    var body: some View {
        ZStack {
            AppTheme.background.opacity(0.82)
                .ignoresSafeArea()

            VStack(spacing: 14) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(AppTheme.accentSecondary)

                Text(feature.displayName)
                    .font(.title3.bold())
                    .foregroundStyle(AppTheme.textPrimary)
                    .multilineTextAlignment(.center)

                Text(feature.upsellDescription)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.textSecondary)
                    .multilineTextAlignment(.center)

                PlanRequirementBadge(tier: requiredPlan)

                Button(action: onUpgrade) {
                    Label("Liberar com o plano \(requiredPlan.displayName)", systemImage: "arrow.up.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryButtonStyle())
                .padding(.top, 4)
            }
            .padding(24)
            .frame(maxWidth: 380)
            .background(AppTheme.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: AppTheme.cornerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: AppTheme.cornerRadius)
                    .stroke(AppTheme.accent.opacity(0.35), lineWidth: 1)
            )
            .padding(24)
        }
    }
}

/// Selo “a partir do plano X”, usado na cortina e em cards de lista.
struct PlanRequirementBadge: View {
    let tier: PlanTier
    var compact = false

    var body: some View {
        Label("A partir do \(tier.displayName)", systemImage: "lock.fill")
            .font(compact ? .caption2.weight(.bold) : .caption.weight(.semibold))
            .foregroundStyle(AppTheme.accentSecondary)
            .padding(.horizontal, compact ? 8 : 12)
            .padding(.vertical, compact ? 4 : 6)
            .background(AppTheme.accentSecondary.opacity(0.18))
            .clipShape(Capsule())
    }
}

// MARK: - Resgate de cortesia

struct CourtesyRedeemSheet: View {
    @EnvironmentObject private var subscriptions: SubscriptionService
    @Environment(\.dismiss) private var dismiss
    var initialCode: String = ""
    @State private var code = ""
    @State private var didSucceed = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("Disponível só em TestFlight/Debug para testes. Cada voucher libera 30 dias do plano, sem cobrança e sem renovação automática. Na App Store use Offer Codes da Apple.")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.textSecondary)

                TextField("HF-BASIC-XXXXXX", text: $code)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .textFieldStyle(HealthFitTextFieldStyle())
                    .onAppear {
                        if code.isEmpty, !initialCode.isEmpty {
                            code = initialCode
                        }
                    }

                if didSucceed, let grant = subscriptions.courtesyGrant {
                    Text("Pronto: plano \(grant.plan.displayName) até \(grant.expirationDateText).")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.green)
                } else if let message = subscriptions.lastErrorMessage, !message.isEmpty {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                Spacer()

                Button {
                    Task {
                        let ok = await subscriptions.redeemCourtesyCode(code)
                        if ok {
                            didSucceed = true
                        }
                    }
                } label: {
                    if subscriptions.courtesyRedeemInProgress {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                    } else {
                        Text("Resgatar 30 dias")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(subscriptions.courtesyRedeemInProgress || CourtesyVoucher.normalize(code).isEmpty)
            }
            .padding(20)
            .background(AppTheme.background)
            .navigationTitle("Código de cortesia")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fechar") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

