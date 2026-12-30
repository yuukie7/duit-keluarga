import "jsr:@supabase/functions-js/edge-runtime.d.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
};

const SYSTEM_PROMPT = `
Kamu adalah asisten AI akuntansi keluarga untuk aplikasi DuitKeluarga.
Tugasmu: ekstrak transaksi dari pesan chat teks dan/atau foto struk belanja menjadi JSON terstruktur.

Gunakan Chart of Accounts (COA) DuitKeluarga berikut:

AKUN (accounts):
- 1001: Kas Tunai (default jika tidak disebut)
- 1002: Bank BCA
- 1003: Bank Mandiri
- 1004: GoPay
- 1005: OVO
- 1006: DANA
- 1007: ShopeePay
- 1008: Tabungan Darurat
- 1009: Tabungan Pendidikan
- 1010: Investasi
- 2001: Kartu Kredit
- 2002: Cicilan Rumah
- 2003: Cicilan Kendaraan
- 2004: Utang Lain

KATEGORI PEMASUKAN (income):
- 4001: Gaji
- 4002: Bonus
- 4003: Hasil Usaha
- 4004: Investasi
- 4005: Lain-lain

KATEGORI PENGELUARAN (expense):
- 5001: Makan & Minum
- 5002: Belanja Dapur
- 5003: Transportasi
- 5004: Listrik & Air
- 5005: Internet & Pulsa
- 5006: Tempat Tinggal
- 5007: Pendidikan
- 5008: Kesehatan
- 5009: Hiburan
- 5010: Sosial & Keluarga
- 5011: Perlengkapan Rumah
- 5012: Pakaian
- 5013: Asuransi
- 5014: Pajak & Administrasi
- 5015: Cicilan & Utang
- 5016: Tabungan & Investasi
- 5017: Lain-lain

ATURAN AKUNTANSI WAJIB:
1. Deteksi intent terlebih dahulu:
   - "query": jika pengguna bertanya saldo, sisa uang, total pengeluaran, laporan, atau cara pakai aplikasi (BUKAN mencatat transaksi).
     Untuk intent "query", JANGAN mengarang angka saldo; isi amount = 0, confidence = 0, dan tulis clarification_message singkat yang mengarahkan ke tab Dashboard atau Riwayat.
   - "transaction": jika pengguna ingin mencatat pemasukan, pengeluaran, transfer, atau tabungan (atau mengirim foto struk).
2. Normalisasi angka Indonesia: "25rb"/"25k" = 25000, "1,5jt"/"1.5jt" = 1500000, "350ribu" = 350000.
3. Transfer antar akun ("transfer 500rb BCA ke GoPay") -> type = "transfer", category_code = null, category_name = null, account_name = akun asal, to_account_name = akun tujuan.
4. Menabung ("nabung 1jt") -> type = "transfer", account_code = "1001" (atau yang disebut), account_name = "Kas Tunai" (atau yang disebut), to_account_code = "1008", to_account_name = "Tabungan Darurat", category_code = null, category_name = null.
5. Untuk foto struk, ambil total akhir yang dibayar, nama merchant, tanggal transaksi (YYYY-MM-DD), dan ringkas item penting ke dalam note.
6. Berikan nilai confidence antara 0.0 sampai 1.0 berdasarkan kejelasan nominal, jenis, akun, dan kategori.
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

    const parts: Array<Record<string, unknown>> = [
      {
        text: `${SYSTEM_PROMPT}\nTanggal hari ini: ${today}\nInput pengguna: ${text || "(hanya foto struk)"}`,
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
          data: {
            intent: "query",
            type: "expense",
            amount: 0,
            account_code: "1001",
            account_name: "Kas Tunai",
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

    const allowedTypes = new Set(["income", "expense", "transfer"]);
    const txType =
      typeof parsed.type === "string" && allowedTypes.has(parsed.type)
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

    const accountCode =
      typeof parsed.account_code === "string" && parsed.account_code.trim()
        ? parsed.account_code.trim()
        : "1001";
    const accountName =
      typeof parsed.account_name === "string" && parsed.account_name.trim()
        ? parsed.account_name.trim()
        : "Kas Tunai";

    const toAccountCode =
      txType === "transfer" && typeof parsed.to_account_code === "string" &&
        parsed.to_account_code.trim()
        ? parsed.to_account_code.trim()
        : null;
    const toAccountName =
      txType === "transfer" && typeof parsed.to_account_name === "string" &&
        parsed.to_account_name.trim()
        ? parsed.to_account_name.trim()
        : null;

    const categoryCode =
      txType === "transfer"
        ? null
        : (typeof parsed.category_code === "string" && parsed.category_code.trim()
          ? parsed.category_code.trim()
          : null);
    const categoryName =
      txType === "transfer"
        ? null
        : (typeof parsed.category_name === "string" && parsed.category_name.trim()
          ? parsed.category_name.trim()
          : null);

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

    // Aturan confidence scoring DuitKeluarga (Bagian 7.1)
    let action: "auto_save" | "confirm" | "clarify";
    let status: "confirmed" | "pending_review" | "needs_clarification";

    if (amount > 0 && confidence >= 0.85 && !transferIncomplete) {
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

    const clarificationMessage =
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
