import "jsr:@supabase/functions-js/edge-runtime.d.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
};

interface AccountRow {
  code: string;
  name: string;
  account_group: "asset" | "liability";
  sub_group: string;
}

interface CategoryRow {
  code: string;
  name: string;
  type: "income" | "expense";
}

interface LiveCoa {
  accounts: AccountRow[];
  categories: CategoryRow[];
  source: "live" | "fallback";
}

const DEFAULT_ACCOUNTS: AccountRow[] = [
  { code: "1001", name: "Kas Tunai", account_group: "asset", sub_group: "Tunai & Bank" },
  { code: "1002", name: "Bank BCA", account_group: "asset", sub_group: "Tunai & Bank" },
  { code: "1003", name: "Bank Mandiri", account_group: "asset", sub_group: "Tunai & Bank" },
  { code: "1004", name: "GoPay", account_group: "asset", sub_group: "E-Wallet" },
  { code: "1005", name: "OVO", account_group: "asset", sub_group: "E-Wallet" },
  { code: "1006", name: "DANA", account_group: "asset", sub_group: "E-Wallet" },
  { code: "1007", name: "ShopeePay", account_group: "asset", sub_group: "E-Wallet" },
  { code: "1008", name: "Tabungan Darurat", account_group: "asset", sub_group: "Tabungan" },
  { code: "1009", name: "Tabungan Pendidikan", account_group: "asset", sub_group: "Tabungan" },
  { code: "1010", name: "Investasi", account_group: "asset", sub_group: "Investasi" },
  { code: "2001", name: "Kartu Kredit", account_group: "liability", sub_group: "Kartu Kredit" },
  { code: "2002", name: "Cicilan Rumah", account_group: "liability", sub_group: "Cicilan & KPR" },
  { code: "2003", name: "Cicilan Kendaraan", account_group: "liability", sub_group: "Cicilan Kendaraan" },
  { code: "2004", name: "Utang Lain", account_group: "liability", sub_group: "Utang Lain" },
];

const DEFAULT_CATEGORIES: CategoryRow[] = [
  { code: "4001", name: "Gaji", type: "income" },
  { code: "4002", name: "Bonus", type: "income" },
  { code: "4003", name: "Hasil Usaha", type: "income" },
  { code: "4004", name: "Investasi", type: "income" },
  { code: "4005", name: "Lain-lain", type: "income" },
  { code: "5001", name: "Makan & Minum", type: "expense" },
  { code: "5002", name: "Belanja Dapur", type: "expense" },
  { code: "5003", name: "Transportasi", type: "expense" },
  { code: "5004", name: "Listrik & Air", type: "expense" },
  { code: "5005", name: "Internet & Pulsa", type: "expense" },
  { code: "5006", name: "Tempat Tinggal", type: "expense" },
  { code: "5007", name: "Pendidikan", type: "expense" },
  { code: "5008", name: "Kesehatan", type: "expense" },
  { code: "5009", name: "Hiburan", type: "expense" },
  { code: "5010", name: "Sosial & Keluarga", type: "expense" },
  { code: "5011", name: "Perlengkapan Rumah", type: "expense" },
  { code: "5012", name: "Pakaian", type: "expense" },
  { code: "5013", name: "Asuransi", type: "expense" },
  { code: "5014", name: "Pajak & Administrasi", type: "expense" },
  { code: "5015", name: "Cicilan & Utang", type: "expense" },
  { code: "5016", name: "Tabungan & Investasi", type: "expense" },
  { code: "5017", name: "Lain-lain", type: "expense" },
];

async function fetchLiveCoa(req: Request): Promise<LiveCoa> {
  const supabaseUrl = Deno.env.get("SUPABASE_URL")?.replace(/\/+$/, "");
  const anonKey =
    Deno.env.get("SUPABASE_ANON_KEY") ?? req.headers.get("apikey") ?? "";
  const authHeader = req.headers.get("Authorization") ?? "";

  if (!supabaseUrl || !anonKey || !authHeader.startsWith("Bearer ")) {
    return {
      accounts: DEFAULT_ACCOUNTS,
      categories: DEFAULT_CATEGORIES,
      source: "fallback",
    };
  }

  try {
    const headers = {
      apikey: anonKey,
      Authorization: authHeader,
      Accept: "application/json",
    };

    const [accRes, catRes] = await Promise.all([
      fetch(
        `${supabaseUrl}/rest/v1/accounts?select=code,name,account_group,sub_group&is_active=eq.true&order=code.asc`,
        { headers, signal: AbortSignal.timeout(4000) },
      ),
      fetch(
        `${supabaseUrl}/rest/v1/categories?select=code,name,type&is_active=eq.true&order=code.asc`,
        { headers, signal: AbortSignal.timeout(4000) },
      ),
    ]);

    if (!accRes.ok || !catRes.ok) {
      return {
        accounts: DEFAULT_ACCOUNTS,
        categories: DEFAULT_CATEGORIES,
        source: "fallback",
      };
    }

    const rawAccounts = await accRes.json();
    const rawCategories = await catRes.json();

    const accounts: AccountRow[] = Array.isArray(rawAccounts)
      ? rawAccounts
        .filter((a) => a && typeof a.code === "string" && typeof a.name === "string")
        .map((a) => ({
          code: a.code.trim(),
          name: a.name.trim(),
          account_group: a.account_group === "liability" ? "liability" : "asset",
          sub_group: typeof a.sub_group === "string" && a.sub_group.trim()
            ? a.sub_group.trim()
            : (a.account_group === "liability" ? "Utang Lain" : "Tunai & Bank"),
        }))
      : [];

    const categories: CategoryRow[] = Array.isArray(rawCategories)
      ? rawCategories
        .filter((c) =>
          c &&
          typeof c.code === "string" &&
          typeof c.name === "string" &&
          (c.type === "income" || c.type === "expense")
        )
        .map((c) => ({
          code: c.code.trim(),
          name: c.name.trim(),
          type: c.type,
        }))
      : [];

    if (accounts.length === 0) {
      return {
        accounts: DEFAULT_ACCOUNTS,
        categories: categories.length > 0 ? categories : DEFAULT_CATEGORIES,
        source: "fallback",
      };
    }

    return {
      accounts,
      categories: categories.length > 0 ? categories : DEFAULT_CATEGORIES,
      source: "live",
    };
  } catch {
    return {
      accounts: DEFAULT_ACCOUNTS,
      categories: DEFAULT_CATEGORIES,
      source: "fallback",
    };
  }
}

function getDefaultAssetAccount(accounts: AccountRow[]): AccountRow {
  return (
    accounts.find((a) => a.account_group === "asset" && a.code === "1001") ??
    accounts.find((a) => a.account_group === "asset") ??
    accounts[0]
  );
}

function buildSystemPrompt(coa: LiveCoa): string {
  const assetAccounts = coa.accounts.filter((a) => a.account_group === "asset");
  const liabilityAccounts = coa.accounts.filter((a) => a.account_group === "liability");
  const defaultAsset = getDefaultAssetAccount(coa.accounts);

  const assetLines = assetAccounts.length > 0
    ? assetAccounts
      .map((a) => {
        const suffix = a.code === defaultAsset.code ? " (default jika tidak disebut)" : "";
        return `- ${a.code}: ${a.name} [${a.sub_group}]${suffix}`;
      })
      .join("\n")
    : "- (Belum ada akun aset terdaftar)";

  const liabilityLines = liabilityAccounts.length > 0
    ? liabilityAccounts
      .map((a) => `- ${a.code}: ${a.name} [${a.sub_group}]`)
      .join("\n")
    : "- (Belum ada akun hutang/kewajiban terdaftar)";

  const incomeLines = coa.categories
    .filter((c) => c.type === "income")
    .map((c) => `- ${c.code}: ${c.name}`)
    .join("\n");

  const expenseLines = coa.categories
    .filter((c) => c.type === "expense")
    .map((c) => `- ${c.code}: ${c.name}`)
    .join("\n");

  return `
Kamu adalah asisten AI akuntansi keluarga untuk aplikasi DuitKeluarga.
Tugasmu: ekstrak transaksi dari pesan chat teks dan/atau foto struk belanja menjadi JSON terstruktur.

Gunakan HANYA Chart of Accounts (COA) aktif milik keluarga berikut:

AKUN ASET (asset):
${assetLines}

AKUN HUTANG / KEWAJIBAN (liability):
${liabilityLines}

KATEGORI PEMASUKAN (income):
${incomeLines || "- (Tidak ada kategori pemasukan)"}

KATEGORI PENGELUARAN (expense):
${expenseLines || "- (Tidak ada kategori pengeluaran)"}

ATURAN AKUNTANSI WAJIB:
1. Deteksi intent terlebih dahulu:
   - "query": jika pengguna bertanya saldo, sisa uang, total pengeluaran, laporan, atau cara pakai aplikasi (BUKAN mencatat transaksi).
     Untuk intent "query", JANGAN mengarang angka saldo; isi amount = 0, confidence = 0, dan tulis clarification_message singkat yang mengarahkan ke tab Dashboard atau Riwayat.
   - "transaction": jika pengguna ingin mencatat pemasukan, pengeluaran, transfer, tabungan, pinjaman, atau cicilan (atau mengirim foto struk).
2. Normalisasi angka Indonesia: "25rb"/"25k" = 25000, "1,5jt"/"1.5jt" = 1500000, "350ribu" = 350000.
3. Transfer antar akun ("transfer 500rb BCA ke GoPay") -> type = "transfer", category_code = null, category_name = null, account_code/account_name = akun asal, to_account_code/to_account_name = akun tujuan.
4. Menabung ("nabung 1jt") -> type = "transfer", category_code = null, category_name = null, arahkan to_account ke akun bertipe [Tabungan] yang tersedia di daftar. Jika tidak ada akun [Tabungan], turunkan confidence <= 0.7 dan tulis clarification_message singkat.
5. Hutang, Cicilan, & Kartu Kredit:
   - Bayar cicilan/tagihan hutang ("bayar cicilan motor 1jt dari BCA"): jika akun hutang/kewajiban terkait ADA di daftar AKUN HUTANG / KEWAJIBAN, catat sebagai type = "transfer", account = akun aset pembayar, to_account = akun hutang tersebut, category_code = null, category_name = null (otomatis mengurangi sisa hutang).
   - Jika akun hutang TIDAK ada di daftar, atau yang dibayar adalah bunga/denda/biaya admin: catat sebagai type = "expense" dengan kategori paling sesuai (utamakan "Cicilan & Utang" / 5015 jika tersedia) dan account = akun aset pembayar.
   - Belanja/pengeluaran memakai Kartu Kredit/PayLater: jika akunnya ada di daftar AKUN HUTANG / KEWAJIBAN, catat sebagai type = "expense", account = akun liability tersebut, dan kategori sesuai barang/jasanya (otomatis menambah tagihan).
   - Terima/tarik pinjaman ("pinjam 3jt masuk BCA"): jika akun liability terkait ada di daftar, catat sebagai type = "transfer", account = akun liability, to_account = akun aset penerima.
   - Refund/cashback ke Kartu Kredit: catat sebagai type = "income", account = akun liability terkait.
6. Jangan mengarang kode akun yang tidak ada di daftar. Jika akun yang disebut pengguna tidak tersedia, tetap isi account_name sesuai ucapan pengguna, set account_code = null, turunkan confidence <= 0.75, dan tulis clarification_message singkat.
7. Untuk foto struk, ambil total akhir yang dibayar, nama merchant, tanggal transaksi (YYYY-MM-DD), dan ringkas item penting ke dalam note.
8. Berikan nilai confidence antara 0.0 sampai 1.0 berdasarkan kejelasan nominal, jenis, akun, dan kategori.
   - Jika nominal tidak ada atau tidak terbaca -> amount = 0, confidence <= 0.4.

Kembalikan HANYA JSON valid dengan format:
{
  "intent": "transaction" | "query",
  "type": "income" | "expense" | "transfer",
  "amount": number,
  "account_code": string | null,
  "account_name": string,
  "to_account_code": string | null,
  "to_account_name": string | null,
  "category_code": string | null,
  "category_name": string | null,
  "merchant": string | null,
  "date": "YYYY-MM-DD",
  "note": string,
  "confidence": number,
  "clarification_message": string | null
}
`;
}

function findAccount(
  accounts: AccountRow[],
  code: string | null,
  name: string | null,
): AccountRow | null {
  if (code) {
    const byCode = accounts.find((a) => a.code === code);
    if (byCode) return byCode;
  }
  if (name) {
    const lower = name.toLowerCase();
    const exact = accounts.find((a) => a.name.toLowerCase() === lower);
    if (exact) return exact;
    if (lower.length >= 3) {
      const partials = accounts.filter(
        (a) =>
          a.name.toLowerCase().includes(lower) ||
          lower.includes(a.name.toLowerCase()),
      );
      if (partials.length === 1) return partials[0];
    }
  }
  return null;
}

function findCategory(
  categories: CategoryRow[],
  type: "income" | "expense",
  code: string | null,
  name: string | null,
): CategoryRow | null {
  const pool = categories.filter((c) => c.type === type);
  if (code) {
    const byCode = pool.find((c) => c.code === code);
    if (byCode) return byCode;
  }
  if (name) {
    const lower = name.toLowerCase();
    const exact = pool.find((c) => c.name.toLowerCase() === lower);
    if (exact) return exact;
  }
  return null;
}

interface ParseRequest {
  text?: string;
  image_base64?: string;
  image_mime_type?: string;
  today?: string;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    const apiKey = Deno.env.get("GEMINI_API_KEY");
    if (!apiKey) {
      return new Response(
        JSON.stringify({ error: "GEMINI_API_KEY belum dikonfigurasi di Supabase Secrets" }),
        { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }

    const body: ParseRequest = await req.json();
    const text = body.text?.trim() ?? "";
    const today =
      typeof body.today === "string" && /^\d{4}-\d{2}-\d{2}$/.test(body.today)
        ? body.today
        : new Date().toISOString().slice(0, 10);

    if (!text && !body.image_base64) {
      return new Response(
        JSON.stringify({ error: "Kirim minimal text atau image_base64" }),
        { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }

    const coa = await fetchLiveCoa(req);
    const systemPrompt = buildSystemPrompt(coa);

    const parts: Array<Record<string, unknown>> = [
      {
        text: `${systemPrompt}\nTanggal hari ini: ${today}\nInput pengguna: ${text || "(hanya foto struk)"}`,
      },
    ];

    if (body.image_base64) {
      parts.push({
        inline_data: {
          mime_type: body.image_mime_type ?? "image/jpeg",
          data: body.image_base64,
        },
      });
    }

    const primaryModel = (Deno.env.get("GEMINI_MODEL") ?? "gemini-3.5-flash-lite").trim();
    const candidateModels = Array.from(
      new Set([primaryModel, "gemini-3.5-flash-lite", "gemini-3.1-flash-lite"]),
    );
    const geminiPayload = JSON.stringify({
      contents: [{ parts }],
      generationConfig: {
        temperature: 0.1,
        responseMimeType: "application/json",
      },
    });
    const retryDelaysMs = [500, 1200];

    let geminiRes: Response | null = null;
    let lastErrorText = "";
    let lastStatus = 502;
    let usedModel = primaryModel;

    outer: for (const modelName of candidateModels) {
      usedModel = modelName;
      const url =
        `https://generativelanguage.googleapis.com/v1beta/models/${modelName}:generateContent?key=${apiKey}`;

      for (let attempt = 0; attempt <= retryDelaysMs.length; attempt++) {
        const res = await fetch(url, {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: geminiPayload,
        });

        if (res.ok) {
          geminiRes = res;
          break outer;
        }

        lastStatus = res.status;
        lastErrorText = await res.text();
        const isTransient = res.status === 429 || res.status === 503 || res.status === 504;
        if (!isTransient) {
          geminiRes = res;
          break outer;
        }

        if (attempt < retryDelaysMs.length) {
          await new Promise((r) => setTimeout(r, retryDelaysMs[attempt]));
        }
      }
    }

    if (!geminiRes || !geminiRes.ok) {
      let parsedDetail: unknown = lastErrorText;
      try {
        parsedDetail = JSON.parse(lastErrorText);
      } catch {
        // biarkan teks mentah
      }
      const statusOut =
        lastStatus === 429 || lastStatus === 503 || lastStatus === 504
          ? lastStatus
          : 502;
      return new Response(
        JSON.stringify({
          error: "Gagal memanggil Gemini API",
          model: usedModel,
          detail: parsedDetail,
        }),
        { status: statusOut, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }

    const geminiData = await geminiRes.json();
    const rawContent = String(
      geminiData?.candidates?.[0]?.content?.parts?.[0]?.text ?? "{}",
    );
    const cleanedJson = rawContent
      .trim()
      .replace(/^```(?:json)?\s*/i, "")
      .replace(/\s*```$/i, "");

    let parsed: Record<string, unknown>;
    try {
      parsed = JSON.parse(cleanedJson || "{}");
    } catch {
      return new Response(
        JSON.stringify({
          error: "Format JSON dari Gemini tidak valid",
          detail: rawContent.slice(0, 300),
        }),
        { status: 502, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }

    const intent = parsed.intent === "query" ? "query" : "transaction";
    const inputMethod = body.image_base64 ? "receipt" : "chat";

    const defaultAccount = getDefaultAssetAccount(coa.accounts);

    if (intent === "query") {
      const msg =
        typeof parsed.clarification_message === "string" &&
          parsed.clarification_message.trim().length > 0
          ? parsed.clarification_message.trim()
          : "Untuk melihat saldo, ringkasan bulanan, atau riwayat transaksi secara akurat, silakan buka tab Dashboard atau Riwayat.";

      return new Response(
        JSON.stringify({
          success: true,
          action: "clarify",
          status: "needs_clarification",
          coa_source: coa.source,
          data: {
            intent: "query",
            type: "expense",
            amount: 0,
            account_code: defaultAccount.code,
            account_name: defaultAccount.name,
            to_account_code: null,
            to_account_name: null,
            category_code: null,
            category_name: null,
            merchant: null,
            date: today,
            note: text,
            confidence: 0,
            input_method: inputMethod,
            clarification_message: msg,
          },
        }),
        { status: 200, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }

    const txType: "income" | "expense" | "transfer" =
      parsed.type === "income" ||
        parsed.type === "expense" ||
        parsed.type === "transfer"
        ? parsed.type
        : "expense";

    const rawConf = Number(parsed.confidence ?? 0);
    const confidence = Number.isFinite(rawConf)
      ? Math.max(0, Math.min(1, rawConf))
      : 0;

    const rawAmount = Number(parsed.amount ?? 0);
    const amount = Number.isFinite(rawAmount) && rawAmount > 0
      ? Math.round(rawAmount)
      : 0;

    const rawAccountCode =
      typeof parsed.account_code === "string" && parsed.account_code.trim()
        ? parsed.account_code.trim()
        : null;
    const rawAccountName =
      typeof parsed.account_name === "string" && parsed.account_name.trim()
        ? parsed.account_name.trim()
        : null;

    const matchedAccount = findAccount(coa.accounts, rawAccountCode, rawAccountName);
    const unmatchedAccount =
      coa.source === "live" &&
      (rawAccountCode !== null || rawAccountName !== null) &&
      matchedAccount === null;

    const accountCode = matchedAccount
      ? matchedAccount.code
      : defaultAccount.code;
    const accountName = matchedAccount
      ? matchedAccount.name
      : defaultAccount.name;

    const rawToAccountCode =
      txType === "transfer" && typeof parsed.to_account_code === "string" &&
        parsed.to_account_code.trim()
        ? parsed.to_account_code.trim()
        : null;
    const rawToAccountName =
      txType === "transfer" && typeof parsed.to_account_name === "string" &&
        parsed.to_account_name.trim()
        ? parsed.to_account_name.trim()
        : null;

    const matchedToAccount = txType === "transfer"
      ? findAccount(coa.accounts, rawToAccountCode, rawToAccountName)
      : null;
    const unmatchedToAccount =
      coa.source === "live" &&
      txType === "transfer" &&
      (rawToAccountCode !== null || rawToAccountName !== null) &&
      matchedToAccount === null;

    const toAccountCode = matchedToAccount
      ? matchedToAccount.code
      : rawToAccountCode;
    const toAccountName = matchedToAccount
      ? matchedToAccount.name
      : rawToAccountName;

    const rawCategoryCode =
      txType === "transfer"
        ? null
        : (typeof parsed.category_code === "string" && parsed.category_code.trim()
          ? parsed.category_code.trim()
          : null);
    const rawCategoryName =
      txType === "transfer"
        ? null
        : (typeof parsed.category_name === "string" && parsed.category_name.trim()
          ? parsed.category_name.trim()
          : null);

    const matchedCategory = txType === "transfer"
      ? null
      : findCategory(coa.categories, txType, rawCategoryCode, rawCategoryName);

    const categoryCode = matchedCategory
      ? matchedCategory.code
      : rawCategoryCode;
    const categoryName = matchedCategory
      ? matchedCategory.name
      : rawCategoryName;

    const sameAccount =
      (toAccountCode !== null && toAccountCode === accountCode) ||
      (toAccountName !== null &&
        toAccountName.toLowerCase() === accountName.toLowerCase());
    const transferIncomplete =
      txType === "transfer" &&
      ((toAccountCode === null && toAccountName === null) || sameAccount);

    const txDate =
      typeof parsed.date === "string" && /^\d{4}-\d{2}-\d{2}$/.test(parsed.date)
        ? parsed.date
        : today;

    const merchant =
      typeof parsed.merchant === "string" && parsed.merchant.trim()
        ? parsed.merchant.trim()
        : null;
    const note =
      typeof parsed.note === "string" && parsed.note.trim()
        ? parsed.note.trim()
        : text;

    const hasUnmatchedLiveAccount =
      coa.source === "live" && (unmatchedAccount || unmatchedToAccount);

    // Aturan confidence scoring DuitKeluarga (Bagian 7.1)
    let action: "auto_save" | "confirm" | "clarify";
    let status: "confirmed" | "pending_review" | "needs_clarification";

    if (
      amount > 0 &&
      confidence >= 0.85 &&
      !transferIncomplete &&
      !hasUnmatchedLiveAccount
    ) {
      action = "auto_save";
      status = "confirmed";
    } else if (amount > 0 && confidence >= 0.6) {
      action = "confirm";
      status = "pending_review";
    } else {
      action = "clarify";
      status = "needs_clarification";
    }

    const parsedClarification =
      typeof parsed.clarification_message === "string" &&
        parsed.clarification_message.trim()
        ? parsed.clarification_message.trim()
        : null;

    const unmatchedAccountMsg = unmatchedToAccount
      ? `Akun tujuan "${rawToAccountName ?? rawToAccountCode ?? "-"}" belum terdaftar di akun aktif keluarga Anda. Tekan Ubah untuk memilih akun lain atau tambahkan dulu di tab Akun.`
      : (unmatchedAccount
        ? `Akun "${rawAccountName ?? rawAccountCode ?? "-"}" belum terdaftar di akun aktif keluarga Anda. Tekan Ubah untuk memilih akun lain atau tambahkan dulu di tab Akun.`
        : null);

    const clarificationMessage =
      unmatchedAccountMsg ??
      parsedClarification ??
      (transferIncomplete
        ? "Akun asal dan akun tujuan transfer belum lengkap atau sama. Tekan Ubah atau ketik contoh: \"transfer 500rb BCA ke GoPay\"."
        : (action === "clarify"
          ? "Bisa perjelas nominal atau jenis transaksinya? Contoh: \"beli kopi 25rb\""
          : null));

    return new Response(
      JSON.stringify({
        success: true,
        action,
        status,
        coa_source: coa.source,
        data: {
          intent: "transaction",
          type: txType,
          amount,
          account_code: accountCode,
          account_name: accountName,
          to_account_code: toAccountCode,
          to_account_name: toAccountName,
          category_code: categoryCode,
          category_name: categoryName,
          merchant,
          date: txDate,
          note,
          confidence,
          input_method: inputMethod,
          clarification_message: clarificationMessage,
        },
      }),
      { status: 200, headers: { ...corsHeaders, "Content-Type": "application/json" } },
    );
  } catch (e) {
    return new Response(
      JSON.stringify({ error: "Internal error", detail: String(e) }),
      { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } },
    );
  }
});
