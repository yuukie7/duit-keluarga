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
1. Normalisasi angka Indonesia: "25rb"/"25k" = 25000, "1,5jt"/"1.5jt" = 1500000, "350ribu" = 350000.
2. Transfer antar akun ("transfer 500rb BCA ke GoPay") -> type = "transfer", category_code = null, category_name = null, account_name = akun asal, to_account_name = akun tujuan.
3. Menabung ("nabung 1jt") -> type = "transfer", account_name = "Kas Tunai" (atau yang disebut), to_account_name = "Tabungan Darurat", category_code = null.
4. Untuk foto struk, ambil total akhir yang dibayar, nama merchant, tanggal transaksi (YYYY-MM-DD), dan ringkas item penting ke dalam note.
5. Berikan nilai confidence antara 0.0 sampai 1.0 berdasarkan kejelasan nominal, jenis, dan kategori.
   - Jika nominal tidak ada/tidak terbaca -> amount = 0, confidence <= 0.4.

Kembalikan HANYA JSON valid dengan format:
{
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
    const today = body.today ?? new Date().toISOString().slice(0, 10);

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

    const geminiModel = Deno.env.get("GEMINI_MODEL") ?? "gemini-2.5-flash";
    const geminiUrl =
      `https://generativelanguage.googleapis.com/v1beta/models/${geminiModel}:generateContent?key=${apiKey}`;

    const geminiRes = await fetch(geminiUrl, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        contents: [{ parts }],
        generationConfig: {
          temperature: 0.1,
          responseMimeType: "application/json",
        },
      }),
    });

    if (!geminiRes.ok) {
      const errText = await geminiRes.text();
      return new Response(
        JSON.stringify({ error: "Gagal memanggil Gemini API", detail: errText }),
        { status: 502, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }

    const geminiData = await geminiRes.json();
    const rawContent =
      geminiData?.candidates?.[0]?.content?.parts?.[0]?.text ?? "{}";
    const parsed = JSON.parse(rawContent);

    const confidence = Number(parsed.confidence ?? 0);
    const amount = Math.round(Number(parsed.amount ?? 0));

    // Aturan confidence scoring DuitKeluarga (Bagian 7.1)
    let action: "auto_save" | "confirm" | "clarify";
    let status: "confirmed" | "pending_review" | "needs_clarification";

    if (amount > 0 && confidence >= 0.85) {
      action = "auto_save";
      status = "confirmed";
    } else if (amount > 0 && confidence >= 0.6) {
      action = "confirm";
      status = "pending_review";
    } else {
      action = "clarify";
      status = "needs_clarification";
    }

    return new Response(
      JSON.stringify({
        success: true,
        action,
        status,
        data: {
          type: parsed.type ?? "expense",
          amount,
          account_code: parsed.account_code ?? "1001",
          account_name: parsed.account_name ?? "Kas Tunai",
          to_account_code: parsed.to_account_code ?? null,
          to_account_name: parsed.to_account_name ?? null,
          category_code: parsed.category_code ?? null,
          category_name: parsed.category_name ?? null,
          merchant: parsed.merchant ?? null,
          date: parsed.date ?? today,
          note: parsed.note ?? text,
          confidence,
          input_method: body.image_base64 ? "receipt" : "chat",
          clarification_message:
            parsed.clarification_message ??
            (action === "clarify"
              ? "Bisa perjelas nominal atau jenis transaksinya? Contoh: \"beli kopi 25rb\""
              : null),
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
