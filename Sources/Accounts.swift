import UIKit

// MARK: - 用户信息接口

struct UserProfile {
    var nick = ""
    var mobile = ""
    var uid = ""
}

extension Api {
    /// mtop.alsc.user.detail.query：返回昵称 userName、脱敏手机号 encryptMobile
    func userDetail() -> UserProfile {
        var p = UserProfile()
        ensureToken()
        let r = call("mtop.alsc.user.detail.query", [:], retry: 2)
        guard let d = r["data"] as? [String: Any] else { return p }
        p.nick = asStr(d["userName"])
        p.mobile = asStr(d["encryptMobile"])
        let lid = asInt(d["localId"])
        if lid > 0 { p.uid = String(lid) }
        return p
    }
}

// MARK: - 账号模型与存储

struct CKAccount: Codable {
    var ck: String = ""
    var nick: String = ""
    var mobile: String = ""
    var uid: String = ""
    var updated: Double = 0

    var title: String {
        if !nick.isEmpty { return nick }
        if !uid.isEmpty { return "账号" + uid }
        return "未命名账号"
    }
}

final class AccountStore {
    static let shared = AccountStore()
    private let accKey = "ck_accounts_v1"
    private let selKey = "ck_selected_v1"
    private(set) var accounts: [CKAccount] = []
    private(set) var selected = 0

    init() { reload() }

    func reload() {
        if let d = UserDefaults.standard.data(forKey: accKey),
           let arr = try? JSONDecoder().decode([CKAccount].self, from: d) {
            accounts = arr
        }
        selected = UserDefaults.standard.integer(forKey: selKey)
        if accounts.isEmpty { selected = 0 }
        if selected < 0 || selected >= accounts.count { selected = 0 }
    }

    func persist() {
        if let d = try? JSONEncoder().encode(accounts) {
            UserDefaults.standard.set(d, forKey: accKey)
        }
        UserDefaults.standard.set(selected, forKey: selKey)
    }

    var current: CKAccount? {
        guard !accounts.isEmpty else { return nil }
        if selected < 0 || selected >= accounts.count { return accounts.first }
        return accounts[selected]
    }

    @discardableResult
    func upsert(_ a: CKAccount) -> Int {
        if !a.uid.isEmpty, let i = accounts.firstIndex(where: { $0.uid == a.uid }) {
            accounts[i] = a
            selected = i
        } else if let i = accounts.firstIndex(where: { $0.ck == a.ck }) {
            accounts[i] = a
            selected = i
        } else {
            accounts.append(a)
            selected = accounts.count - 1
        }
        persist()
        return selected
    }

    func remove(at i: Int) {
        guard i >= 0, i < accounts.count else { return }
        accounts.remove(at: i)
        if accounts.isEmpty {
            selected = 0
        } else if selected >= accounts.count {
            selected = accounts.count - 1
        }
        persist()
    }
}

// MARK: - 粘贴 CK 弹窗

final class CkInputViewController: UIViewController {
    var initialText = ""
    var onSave: ((String) -> Void)?

    private let titleLabel = UILabel()
    private let tipLabel = UILabel()
    private let textView = UITextView()
    private let cancelBtn = UIButton(type: .system)
    private let saveBtn = UIButton(type: .system)

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = clrBG

        titleLabel.text = "粘贴 Cookie"
        titleLabel.textColor = clrTxt
        titleLabel.font = .boldSystemFont(ofSize: 16)
        view.addSubview(titleLabel)

        tipLabel.text = "整段粘贴淘宝/饿了么 Cookie，不要带中文说明文字"
        tipLabel.textColor = clrSub
        tipLabel.font = .systemFont(ofSize: 11)
        tipLabel.numberOfLines = 2
        view.addSubview(tipLabel)

        textView.backgroundColor = clrCard
        textView.layer.cornerRadius = 10
        textView.layer.borderWidth = 1
        textView.layer.borderColor = clrLine.cgColor
        textView.textColor = clrTxt
        textView.font = .systemFont(ofSize: 12)
        textView.textContainerInset = UIEdgeInsets(top: 8, left: 6, bottom: 8, right: 6)
        textView.keyboardType = .asciiCapable
        textView.autocorrectionType = .no
        textView.autocapitalizationType = .none
        textView.text = initialText
        view.addSubview(textView)

        styleButton(cancelBtn, "取消", clrCard, clrTxt)
        cancelBtn.layer.borderWidth = 1
        cancelBtn.layer.borderColor = clrLine.cgColor
        cancelBtn.addTarget(self, action: #selector(onCancel), for: .touchUpInside)
        view.addSubview(cancelBtn)

        styleButton(saveBtn, "保存账号", clrGold, color(0x20180A))
        saveBtn.addTarget(self, action: #selector(onSaveTap), for: .touchUpInside)
        view.addSubview(saveBtn)

        let tap = UITapGestureRecognizer(target: self, action: #selector(endEdit))
        tap.cancelsTouchesInView = false
        view.addGestureRecognizer(tap)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        let pad: CGFloat = 16
        let top = view.safeAreaInsets.top + 16
        titleLabel.frame = CGRect(x: pad, y: top, width: w - pad * 2, height: 24)
        tipLabel.frame = CGRect(x: pad, y: titleLabel.frame.maxY + 6, width: w - pad * 2, height: 30)
        let btnH: CGFloat = 44
        let btnY = view.bounds.height - view.safeAreaInsets.bottom - btnH - 12
        textView.frame = CGRect(x: pad, y: tipLabel.frame.maxY + 10, width: w - pad * 2, height: max(120, btnY - tipLabel.frame.maxY - 22))
        let bw = (w - pad * 2 - 10) / 2
        cancelBtn.frame = CGRect(x: pad, y: btnY, width: bw, height: btnH)
        saveBtn.frame = CGRect(x: pad + bw + 10, y: btnY, width: bw, height: btnH)
    }

    @objc private func endEdit() { view.endEditing(true) }

    @objc private func onCancel() { dismiss(animated: true, completion: nil) }

    @objc private func onSaveTap() {
        let raw = (textView.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty { return }
        let cb = onSave
        dismiss(animated: true) { cb?(raw) }
    }
}

// MARK: - 主界面：账号 + 商品列表

final class AccountListViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private let addBtn = UIButton(type: .system)
    private let fetchBtn = UIButton(type: .system)
    private let chipScroll = UIScrollView()
    private let seg = UISegmentedControl(items: ["可兑换 0", "星不够 0"])
    private let table = UITableView(frame: .zero, style: .plain)
    private let statusLabel = UILabel()
    private let balance = UILabel()

    private var all: [MallItem] = []
    private var shown: [MallItem] = []
    private var tabIndex = 0
    private var api: Api?
    private var busy = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = clrBG
        title = "幸运星 · 兑换商城"

        balance.font = .boldSystemFont(ofSize: 13)
        balance.textColor = clrGold
        balance.text = "幸运星 —"
        navigationItem.rightBarButtonItem = UIBarButtonItem(customView: balance)

        styleButton(addBtn, "＋ 新增账号", clrGold, color(0x20180A))
        addBtn.addTarget(self, action: #selector(onAdd), for: .touchUpInside)
        view.addSubview(addBtn)

        styleButton(fetchBtn, "获取商品列表", clrCard, clrTxt)
        fetchBtn.layer.borderWidth = 1
        fetchBtn.layer.borderColor = clrLine.cgColor
        fetchBtn.addTarget(self, action: #selector(onFetch), for: .touchUpInside)
        view.addSubview(fetchBtn)

        chipScroll.showsHorizontalScrollIndicator = false
        chipScroll.alwaysBounceHorizontal = true
        view.addSubview(chipScroll)

        seg.selectedSegmentIndex = 0
        seg.selectedSegmentTintColor = clrGold
        seg.setTitleTextAttributes([.foregroundColor: color(0x20180A)], for: .selected)
        seg.setTitleTextAttributes([.foregroundColor: clrSub], for: .normal)
        seg.addTarget(self, action: #selector(onTab), for: .valueChanged)
        view.addSubview(seg)

        table.backgroundColor = .clear
        table.separatorStyle = .none
        table.dataSource = self
        table.delegate = self
        table.register(MallCell.self, forCellReuseIdentifier: "cell")
        table.rowHeight = 90
        table.keyboardDismissMode = .onDrag
        view.addSubview(table)

        statusLabel.textColor = clrSub
        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.numberOfLines = 2
        view.addSubview(statusLabel)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        AccountStore.shared.reload()
        rebuildChips()
        if AccountStore.shared.current == nil {
            statusLabel.text = "点「＋ 新增账号」粘贴 Cookie，识别昵称后即可读商城。"
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        let pad: CGFloat = 14
        let top = view.safeAreaInsets.top + 8
        let bw = (w - pad * 2 - 8) / 2
        addBtn.frame = CGRect(x: pad, y: top, width: bw, height: 42)
        fetchBtn.frame = CGRect(x: pad + bw + 8, y: top, width: bw, height: 42)
        var y = addBtn.frame.maxY + 8
        chipScroll.frame = CGRect(x: 0, y: y, width: w, height: 46)
        y += 52
        seg.frame = CGRect(x: pad, y: y, width: w - pad * 2, height: 32)
        y += 40
        let statusH: CGFloat = 32
        let bottom = view.safeAreaInsets.bottom
        table.frame = CGRect(x: 0, y: y, width: w, height: max(120, view.bounds.height - y - statusH - bottom))
        statusLabel.frame = CGRect(x: pad, y: table.frame.maxY + 2, width: w - pad * 2, height: statusH)
    }

    // MARK: 账号区

    private func rebuildChips() {
        chipScroll.subviews.forEach { $0.removeFromSuperview() }
        let store = AccountStore.shared
        var x: CGFloat = 14
        for (i, acc) in store.accounts.enumerated() {
            let b = UIButton(type: .system)
            b.frame = CGRect(x: x, y: 0, width: 132, height: 44)
            b.backgroundColor = i == store.selected ? clrGold.withAlphaComponent(0.18) : clrCard
            b.layer.cornerRadius = 12
            b.layer.borderWidth = 1
            b.layer.borderColor = (i == store.selected ? clrGold : clrLine).cgColor
            b.tag = i
            b.addTarget(self, action: #selector(onChip(_:)), for: .touchUpInside)

            let n = UILabel(frame: CGRect(x: 10, y: 6, width: 112, height: 18))
            n.text = acc.title
            n.textColor = i == store.selected ? clrGold : clrTxt
            n.font = .boldSystemFont(ofSize: 12)
            n.adjustsFontSizeToFitWidth = true
            n.minimumScaleFactor = 0.7
            b.addSubview(n)

            let m = UILabel(frame: CGRect(x: 10, y: 24, width: 112, height: 14))
            m.text = acc.mobile.isEmpty ? (acc.uid.isEmpty ? "已登录" : "ID " + acc.uid) : acc.mobile
            m.textColor = clrSub
            m.font = .systemFont(ofSize: 10)
            b.addSubview(m)

            chipScroll.addSubview(b)
            x += 140
        }
        chipScroll.contentSize = CGSize(width: max(x, view.bounds.width), height: 44)
    }

    @objc private func onAdd() {
        let vc = CkInputViewController()
        vc.modalPresentationStyle = .pageSheet
        vc.onSave = { [weak self] ck in self?.saveAccount(ck: ck, isUpdate: false) }
        present(vc, animated: true, completion: nil)
    }

    private func saveAccount(ck: String, isUpdate: Bool) {
        let clean = ck.replacingOccurrences(of: "[\\u4e00-\\u9fa5\\r\\n\\t]", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        status("正在识别账号…")
        DispatchQueue.global().async {
            let a = Api(cookie: clean)
            a.ensureToken()
            let p = a.userDetail()
            DispatchQueue.main.async {
                var acc = CKAccount()
                acc.ck = clean
                acc.nick = p.nick
                acc.mobile = p.mobile
                acc.uid = p.uid
                acc.updated = Date().timeIntervalSince1970
                AccountStore.shared.upsert(acc)
                self.rebuildChips()
                self.all = []
                self.shown = []
                self.table.reloadData()
                let who = acc.nick.isEmpty ? "账号" : acc.nick
                let tail = acc.mobile.isEmpty ? "" : "（" + acc.mobile + "）"
                self.status((isUpdate ? "已更新 CK：" : "已添加：") + who + tail + (acc.nick.isEmpty ? "，昵称未取到" : ""))
            }
        }
    }

    @objc private func onChip(_ sender: UIButton) {
        let i = sender.tag
        let store = AccountStore.shared
        guard i >= 0, i < store.accounts.count else { return }
        store.selected = i
        store.persist()
        rebuildChips()
        let acc = store.accounts[i]
        let sheet = UIAlertController(title: acc.title + (acc.mobile.isEmpty ? "" : "  " + acc.mobile), message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "更新 CK", style: .default) { [weak self] _ in
            let vc = CkInputViewController()
            vc.initialText = acc.ck
            vc.modalPresentationStyle = .pageSheet
            vc.onSave = { ck in self?.saveAccount(ck: ck, isUpdate: true) }
            self?.present(vc, animated: true, completion: nil)
        })
        sheet.addAction(UIAlertAction(title: "复制 CK", style: .default) { [weak self] _ in
            UIPasteboard.general.string = acc.ck
            self?.status("已复制 " + acc.title + " 的 Cookie")
        })
        sheet.addAction(UIAlertAction(title: "删除 CK", style: .destructive) { [weak self] _ in
            let ok = UIAlertController(title: "删除账号？", message: acc.title, preferredStyle: .alert)
            ok.addAction(UIAlertAction(title: "取消", style: .cancel, completion: nil))
            ok.addAction(UIAlertAction(title: "删除", style: .destructive) { _ in
                AccountStore.shared.remove(at: i)
                self?.api = nil
                self?.all = []
                self?.shown = []
                self?.table.reloadData()
                self?.rebuildChips()
                self?.status("已删除 " + acc.title)
            })
            self?.present(ok, animated: true, completion: nil)
        })
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel, completion: nil))
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = sender
            pop.sourceRect = sender.bounds
        }
        present(sheet, animated: true, completion: nil)
    }

    // MARK: 列表

    private func status(_ s: String) { statusLabel.text = s }

    @objc private func onFetch() { loadList() }

    @objc private func onTab() {
        tabIndex = seg.selectedSegmentIndex
        rebuild()
    }

    private func loadList() {
        guard let acc = AccountStore.shared.current, !acc.ck.isEmpty else {
            status("先点「＋ 新增账号」添加一个账号")
            return
        }
        if busy { return }
        busy = true
        status("正在读取商城（" + acc.title + "）…")
        let a = Api(cookie: acc.ck)
        api = a
        DispatchQueue.global().async {
            a.ensureToken()
            var got: [MallItem] = []
            var err: String?
            var star = -1
            for page in 1...5 {
                let d: [String: Any] = [
                    "bizScene": Api.BIZ_SCENE,
                    "version": Api.PAGE_VERSION,
                    "latitude": a.lat,
                    "longitude": a.lng,
                    "propertyBizType": "STAR",
                    "pageNo": page,
                    "pageSize": 20
                ]
                let r = a.call(Api.MALL_LIST, d, retry: 2)
                let ret = Api.ret(r)
                if !ret.hasPrefix("SUCCESS") { err = ret; break }
                var data = r["data"] as? [String: Any]
                if let inner = data?["data"] as? [String: Any] { data = inner }
                guard let dd = data else { break }
                if let pi = dd["propertyInfo"] as? [String: Any], pi["remainAmount"] != nil {
                    star = asInt(pi["remainAmount"])
                }
                guard let list = dd["list"] as? [[String: Any]] else { break }
                for o in list { got.append(MallItem.from(o)) }
                let more = (dd["hasMore"] as? Bool) ?? false
                if !more || list.isEmpty { break }
                Thread.sleep(forTimeInterval: 0.3)
            }
            DispatchQueue.main.async {
                self.busy = false
                if let e = err, got.isEmpty {
                    self.status("❌ " + e)
                    return
                }
                self.all = got
                if star >= 0 { self.balance.text = "幸运星 \(star)" }
                self.rebuild()
                self.status("共 \(got.count) 件商品" + (err.map { "　读取中断：" + $0 } ?? ""))
            }
        }
    }

    private func rebuild() {
        shown = all.filter { tabIndex == 0 ? $0.affordable : !$0.affordable }
        shown.sort { rank($0) < rank($1) }
        table.reloadData()
        let aff = all.filter { $0.affordable }.count
        seg.setTitle("可兑换 \(aff)", forSegmentAt: 0)
        seg.setTitle("星不够 \(all.count - aff)", forSegmentAt: 1)
    }

    private func rank(_ m: MallItem) -> Int {
        if m.status == "OVER_LIMIT" { return 4 }
        if m.buyableNow { return 0 }
        if m.status == "EXCHANGE_NOT_STARTED" { return 1 }
        return 2
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return shown.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: indexPath) as! MallCell
        cell.bind(shown[indexPath.row])
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let item = shown[indexPath.row]
        guard let acc = AccountStore.shared.current, !acc.ck.isEmpty else {
            status("先添加账号")
            return
        }
        let a = api ?? Api(cookie: acc.ck)
        api = a
        present(GrabViewController(api: a, item: item), animated: true, completion: nil)
    }
}
