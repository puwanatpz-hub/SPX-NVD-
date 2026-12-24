import SwiftUI

// MARK: - Models
enum PayoutCycle: String, CaseIterable, Identifiable {
    case twoWeeks = "2W (จ่าย 15 มี.ค.)"
    case fourWeeks = "4W (จ่าย 26 ก.พ.)"
    var id: String { rawValue }
}

struct PickupPoint: Identifiable, Codable {
    var id = UUID()
    var shopName: String
    var morningParcels: Int
    var afternoonParcels: Int
    var displacementKm: Double

    var totalParcels: Int { morningParcels + afternoonParcels }

    var tierInfo: (rate: Double, minPay: Double, maxPay: Double?, label: String) {
        switch totalParcels {
        case 1...5:     return (7.0, 7,   35,  "1–5")
        case 6...10:    return (6.5, 39,  65,  "6–10")
        case 11...15:   return (6.0, 66,  90,  "11–15")
        case 16...20:   return (5.5, 90,  110, "16–20")
        case 21...25:   return (5.0, 110, 125, "21–25")
        case 26...30:   return (4.5, 125, 135, "26–30")
        case 31...40:   return (4.0, 135, 160, "31–40")
        case 41...50:   return (3.5, 160, 175, "41–50")
        case 51...75:   return (3.0, 175, 225, "51–75")
        case 76...100:  return (2.5, 225, 250, "76–100")
        default:        return (2.0, 250, nil, "101+")
        }
    }

    var calculatedPay: Double {
        guard totalParcels > 0 else { return 0 }
        let t = tierInfo
        let raw = Double(totalParcels) * t.rate
        let floored = max(raw, t.minPay)
        if let maxP = t.maxPay { return min(floored, maxP) }
        return floored
    }
}

struct DailyRecord: Identifiable, Codable {
    var id = UUID()
    var date: Date
    var pickupPoints: [PickupPoint]
    var returnParcels: Int
    var lastMileParcels: Int
    var lastMileRate: Double
    var deductionAmount: Double
    var deductionNote: String

    var totalFMParcels: Int {
        pickupPoints.reduce(0) { $0 + $1.totalParcels }
    }

    var fmBoxPay: Double {
        pickupPoints.reduce(0) { $0 + $1.calculatedPay }
    }

    var avgDisplacement: Double {
        guard !pickupPoints.isEmpty else { return 0 }
        return pickupPoints.reduce(0) { $0 + $1.displacementKm } / Double(pickupPoints.count)
    }

    var multipliedDistance: Double { avgDisplacement * 3.0 }

    var distanceBonus: Double {
        let d = multipliedDistance
        if d <= 10 { return 0 }
        else if d <= 30 { return 110 }
        else if d <= 50 { return 230 }
        else { return 340 }
    }

    var nextBonusHint: String {
        let d = multipliedDistance
        if d <= 10 { return String(format: "อีก %.1f กม. (ระยะ×3) ได้ ฿110", 10.1 - d) }
        if d <= 30 { return String(format: "อีก %.1f กม. (ระยะ×3) ได้ ฿230", 30.1 - d) }
        if d <= 50 { return String(format: "อีก %.1f กม. (ระยะ×3) ได้ ฿340", 50.1 - d) }
        return "ถึงขั้นสูงสุด ฿340 แล้ว"
    }

    var returnPay: Double { Double(returnParcels) * 3.0 }
    var lastMilePay: Double { Double(lastMileParcels) * lastMileRate }
    var firstMileTotal: Double { fmBoxPay + distanceBonus + returnPay }
    var netDailyIncome: Double { firstMileTotal + lastMilePay - deductionAmount }
}

// MARK: - Store
@MainActor
final class RiderStore: ObservableObject {
    @Published var records: [DailyRecord] = [] { didSet { save() } }
    @Published var baseSalary: Double = 0 { didSet { UserDefaults.standard.set(baseSalary, forKey: "spx_baseSalary") } }
    @Published var defaultLastMileRate: Double = 10.0 { didSet { UserDefaults.standard.set(defaultLastMileRate, forKey: "spx_lmRate") } }
    @Published var hubName: String = "Hub หลัก" { didSet { UserDefaults.standard.set(hubName, forKey: "spx_hubName") } }

    private let key = "SPX_NVD_FM_Records_v2"

    init() {
        baseSalary = UserDefaults.standard.double(forKey: "spx_baseSalary")
        let lm = UserDefaults.standard.double(forKey: "spx_lmRate")
        defaultLastMileRate = lm > 0 ? lm : 10.0
        hubName = UserDefaults.standard.string(forKey: "spx_hubName") ?? "Hub หลัก"
        load()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(records) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    private func load() {
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode([DailyRecord].self, from: data) {
            records = decoded
        }
    }

    func records(for cycle: PayoutCycle) -> [DailyRecord] {
        let cal = Calendar(identifier: .buddhist)
        return records.filter { rec in
            let comps = cal.dateComponents([.year, .month, .day], from: rec.date)
            guard comps.year == 2570 else { return false }
            let m = comps.month ?? 0, d = comps.day ?? 0
            switch cycle {
            case .twoWeeks:
                return (m == 1 && d >= 26) || (m == 2 && d <= 25)
            case .fourWeeks:
                return (m == 1 && d >= 26) || (m == 2 && d <= 10)
            }
        }
    }

    func summaryText(for cycle: PayoutCycle) -> String {
        let list = records(for: cycle)
        let fm = list.reduce(0) { $0 + $1.firstMileTotal }
        let lm = list.reduce(0) { $0 + $1.lastMilePay }
        let ded = list.reduce(0) { $0 + $1.deductionAmount }
        let net = baseSalary + fm + lm - ded
        return """
        สรุป \(cycle.rawValue) (\(hubName))
        จำนวนวันที่บันทึก: \(list.count) วัน
        รวมขารับ (ค่ากล่อง+โบนัส+คืน): ฿\(Int(fm))
        รวมขาส่ง: ฿\(Int(lm))
        ฐานเงินเดือน: ฿\(Int(baseSalary))
        หักรวม: -฿\(Int(ded))
        สุทธิคาดการณ์: ฿\(Int(net))
        """
    }
}

// MARK: - Brand Badge (E-Com SPX Style)
struct EComSPXBadge: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white)
                .frame(width: 38, height: 38)
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(Color(red: 0.96, green: 0.32, blue: 0.08), lineWidth: 5)
                .frame(width: 28, height: 28)
            Text("E")
                .font(.system(size: 18, weight: .black, design: .rounded))
                .foregroundColor(Color(red: 0.96, green: 0.32, blue: 0.08))
        }
    }
}

// MARK: - Root
struct ContentView: View {
    @StateObject private var store = RiderStore()
    private let spxOrange = Color(red: 0.96, green: 0.32, blue: 0.08)

    var body: some View {
        TabView {
            FirstMileHomeView(store: store, accent: spxOrange)
                .tabItem { Label("ขารับ (FM)", systemImage: "shippingbox.fill") }

            CycleSummaryView(store: store, accent: spxOrange)
                .tabItem { Label("สรุปงวด", systemImage: "calendar.badge.checkmark") }

            RateTableView(accent: spxOrange)
                .tabItem { Label("เรท 2570", systemImage: "tablecells.fill") }

            SettingsView(store: store, accent: spxOrange)
                .tabItem { Label("ตั้งค่า", systemImage: "gearshape.fill") }
        }
        .tint(spxOrange)
    }
}

// MARK: - First-Mile Main Screen
struct FirstMileHomeView: View {
    @ObservedObject var store: RiderStore
    let accent: Color

    @State private var date = Date()
    @State private var points: [PickupPoint] = []
    @State private var returnParcels = ""
    @State private var lastMileParcels = ""
    @State private var deductionAmount = ""
    @State private var deductionNote = ""

    @State private var editorTarget: PickupPoint?
    @State private var showNewPointSheet = false
    @State private var savedToast = false

    private var draft: DailyRecord {
        DailyRecord(
            date: date,
            pickupPoints: points,
            returnParcels: Int(returnParcels) ?? 0,
            lastMileParcels: Int(lastMileParcels) ?? 0,
            lastMileRate: store.defaultLastMileRate,
            deductionAmount: Double(deductionAmount) ?? 0,
            deductionNote: deductionNote
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    heroCard
                    pickupSection
                    extraSection
                    saveButton
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("อีซี่คอม เอสพีเอ็กซ์")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EComSPXBadge() }
                ToolbarItem(placement: .topBarTrailing) {
                    DatePicker("", selection: $date, displayedComponents: .date)
                        .labelsHidden()
                }
            }
            .sheet(isPresented: $showNewPointSheet) {
                PickupPointEditorSheet(existing: nil) { points.append($0) }
            }
            .sheet(item: $editorTarget) { target in
                PickupPointEditorSheet(existing: target) { updated in
                    if let idx = points.firstIndex(where: { $0.id == updated.id }) {
                        points[idx] = updated
                    }
                }
            }
            .alert("บันทึกเข้าประวัติแล้ว", isPresented: $savedToast) {
                Button("ตกลง", role: .cancel) {}
            }
        }
    }

    private var heroCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("ยอดขารับวันนี้ (\(store.hubName))")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.white.opacity(0.88))
                    Text("฿\(Int(draft.firstMileTotal))")
                        .font(.system(size: 38, weight: .black, design: .rounded))
                        .foregroundColor(.white)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Text("สุทธิรวมวัน: ฿\(Int(draft.netDailyIncome))")
                        .font(.subheadline.bold())
                        .foregroundColor(.white)
                    Text("\(draft.totalFMParcels) ชิ้น · \(points.count) จุด")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.9))
                }
            }

            HStack(spacing: 8) {
                statPill("ค่ากล่อง", "฿\(Int(draft.fmBoxPay))")
                statPill("โบนัสทาง", "฿\(Int(draft.distanceBonus))")
                statPill("คืนร้าน", "฿\(Int(draft.returnPay))")
            }

            Text("ระยะกระจัดเฉลี่ย \(String(format: "%.2f", draft.avgDisplacement)) กม. × 3 = \(String(format: "%.2f", draft.multipliedDistance)) กม. · \(draft.nextBonusHint)")
                .font(.caption2)
                .foregroundColor(.white.opacity(0.95))
        }
        .padding()
        .background(
            LinearGradient(colors: [accent, Color.orange.opacity(0.82)], startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func statPill(_ title: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(title).font(.caption2).foregroundColor(.white.opacity(0.8))
            Text(value).font(.caption.bold()).foregroundColor(.white)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.18))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private var pickupSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("จุดเข้ารับพัสดุ (นับรวมต่อจุด/วัน)")
                    .font(.headline)
                Spacer()
                Button { showNewPointSheet = true } label: {
                    Label("เพิ่มจุด", systemImage: "plus.circle.fill")
                        .font(.subheadline.bold())
                        .foregroundColor(accent)
                }
            }

            if points.isEmpty {
                Text("แตะ 'เพิ่มจุด' เพื่อกรอกจำนวนชิ้นเช้า-บ่าย และระยะกระจัดจาก Hub")
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
            } else {
                ForEach(points) { pt in
                    Button { editorTarget = pt } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(pt.shopName.isEmpty ? "จุดรับพัสดุ" : pt.shopName)
                                    .font(.subheadline.bold())
                                    .foregroundColor(.primary)
                                Text("เช้า \(pt.morningParcels) + บ่าย \(pt.afternoonParcels) = \(pt.totalParcels) ชิ้น (เรท \(pt.tierInfo.label): \(String(format: "%.1f", pt.tierInfo.rate))฿)")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                Text("กระจัด \(String(format: "%.1f", pt.displacementKm)) กม.")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 4) {
                                Text("฿\(Int(pt.calculatedPay))")
                                    .font(.headline.bold())
                                    .foregroundColor(accent)
                                Button(role: .destructive) {
                                    points.removeAll { $0.id == pt.id }
                                } label: {
                                    Image(systemName: "trash").font(.caption)
                                }
                            }
                        }
                        .padding(12)
                        .background(Color(.secondarySystemGroupedBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding()
        .background(Color(.systemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private var extraSection: some View {
        VStack(spacing: 10) {
            rowField("ส่งคืนร้านค้า (3 ฿/ชิ้น)", text: $returnParcels, kb: .numberPad)
            rowField("ขาส่งเสริม (\(String(format: "%.1f", store.defaultLastMileRate)) ฿/ชิ้น)", text: $lastMileParcels, kb: .numberPad)
            rowField("หักค่าปรับ / ของหาย (บาท)", text: $deductionAmount, kb: .decimalPad)
            TextField("หมายเหตุรายการหัก", text: $deductionNote)
                .textFieldStyle(.roundedBorder)
        }
        .padding()
        .background(Color(.systemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private func rowField(_ title: String, text: Binding<String>, kb: UIKeyboardType) -> some View {
        HStack {
            Text(title).font(.subheadline)
            Spacer()
            TextField("0", text: text)
                .keyboardType(kb)
                .multilineTextAlignment(.trailing)
                .frame(width: 96)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    private var saveButton: some View {
        Button {
            store.records.insert(draft, at: 0)
            points = []
            returnParcels = ""
            lastMileParcels = ""
            deductionAmount = ""
            deductionNote = ""
            savedToast = true
        } label: {
            Text("บันทึกยอดวันนี้")
                .font(.headline.bold())
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(accent)
                .clipShape(RoundedRectangle(cornerRadius: 14))
        }
    }
}

struct PickupPointEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let existing: PickupPoint?
    let onSave: (PickupPoint) -> Void

    @State private var shopName = ""
    @State private var morning = ""
    @State private var afternoon = ""
    @State private var distance = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("ข้อมูลจุดรับ") {
                    TextField("ชื่อร้าน / จุดรับ", text: $shopName)
                    TextField("ชิ้นรอบเช้า", text: $morning).keyboardType(.numberPad)
                    TextField("ชิ้นรอบบ่าย", text: $afternoon).keyboardType(.numberPad)
                    TextField("ระยะกระจัดจาก Hub (กม.)", text: $distance).keyboardType(.decimalPad)
                }
            }
            .navigationTitle(existing == nil ? "เพิ่มจุดเข้ารับ" : "แก้ไขจุดเข้ารับ")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("ยกเลิก") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("บันทึก") {
                        let pt = PickupPoint(
                            id: existing?.id ?? UUID(),
                            shopName: shopName,
                            morningParcels: Int(morning) ?? 0,
                            afternoonParcels: Int(afternoon) ?? 0,
                            displacementKm: Double(distance) ?? 0
                        )
                        onSave(pt)
                        dismiss()
                    }
                }
            }
            .onAppear {
                if let pt = existing {
                    shopName = pt.shopName
                    morning = "\(pt.morningParcels)"
                    afternoon = "\(pt.afternoonParcels)"
                    distance = String(format: "%.1f", pt.displacementKm)
                }
            }
        }
    }
}

// MARK: - Cycle Summary
struct CycleSummaryView: View {
    @ObservedObject var store: RiderStore
    let accent: Color
    @State private var cycle: PayoutCycle = .twoWeeks

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("งวดจ่ายเงิน", selection: $cycle) {
                        ForEach(PayoutCycle.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }

                Section("สรุปงวด") {
                    let list = store.records(for: cycle)
                    let fm = list.reduce(0) { $0 + $1.firstMileTotal }
                    let lm = list.reduce(0) { $0 + $1.lastMilePay }
                    let ded = list.reduce(0) { $0 + $1.deductionAmount }
                    LabeledContent("รวมขารับ", value: "฿\(Int(fm))")
                    LabeledContent("รวมขาส่ง", value: "฿\(Int(lm))")
                    LabeledContent("ฐานเงินเดือน", value: "฿\(Int(store.baseSalary))")
                    LabeledContent("หักรวม", value: "-฿\(Int(ded))")
                    LabeledContent("สุทธิคาดการณ์", value: "฿\(Int(store.baseSalary + fm + lm - ded))")
                        .font(.headline)
                        .foregroundColor(accent)
                    ShareLink("คัดลอกข้อความสรุปส่งฮับ", item: store.summaryText(for: cycle))
                }

                Section("ประวัติรายวันทั้งหมด (\(store.records.count))") {
                    ForEach(store.records) { rec in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(rec.date, style: .date).bold()
                                Spacer()
                                Text("฿\(Int(rec.netDailyIncome))").bold().foregroundColor(accent)
                            }
                            Text("FM ฿\(Int(rec.firstMileTotal)) · LM ฿\(Int(rec.lastMilePay)) · หัก ฿\(Int(rec.deductionAmount))")
                                .font(.caption).foregroundColor(.secondary)
                        }
                    }
                    .onDelete { idx in store.records.remove(atOffsets: idx) }
                }
            }
            .navigationTitle("สรุปงวด & ประวัติ")
        }
    }
}

// MARK: - Rate Table
struct RateTableView: View {
    let accent: Color
    private let rows = [
        ("1–5", "7.0", "7–35"), ("6–10", "6.5", "39–65"), ("11–15", "6.0", "66–90"),
        ("16–20", "5.5", "90–110"), ("21–25", "5.0", "110–125"), ("26–30", "4.5", "125–135"),
        ("31–40", "4.0", "135–160"), ("41–50", "3.5", "160–175"), ("51–75", "3.0", "175–225"),
        ("76–100", "2.5", "225–250"), ("101+", "2.0", "250+")
    ]

    var body: some View {
        NavigationStack {
            List {
                Section("ค่ากล่องขารับ (ต่อจุด/วัน)") {
                    ForEach(rows, id: \.0) { r in
                        HStack {
                            Text("\(r.0) ชิ้น")
                            Spacer()
                            Text("\(r.1) ฿/ชิ้น").bold().foregroundColor(accent)
                            Spacer()
                            Text("กรอบ \(r.2) ฿").font(.caption).foregroundColor(.secondary)
                        }
                    }
                }
                Section("โบนัสระยะทาง (กระจัดเฉลี่ย × 3)") {
                    LabeledContent("0–10 กม.", value: "฿0")
                    LabeledContent("11–30 กม.", value: "฿110")
                    LabeledContent("31–50 กม.", value: "฿230")
                    LabeledContent("51 กม.++", value: "฿340")
                }
            }
            .navigationTitle("เรทมีผล 26 ม.ค. 2570")
        }
    }
}

// MARK: - Settings
struct SettingsView: View {
    @ObservedObject var store: RiderStore
    let accent: Color

    var body: some View {
        NavigationStack {
            Form {
                Section("ข้อมูลฮับ & รายได้") {
                    TextField("ชื่อ Hub", text: $store.hubName)
                    HStack {
                        Text("ฐานเงินเดือน")
                        Spacer()
                        TextField("0", value: $store.baseSalary, format: .number)
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 110)
                    }
                    HStack {
                        Text("เรทขาส่ง (฿/ชิ้น)")
                        Spacer()
                        TextField("10", value: $store.defaultLastMileRate, format: .number)
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 110)
                    }
                }
            }
            .navigationTitle("ตั้งค่า")
        }
    }
}
