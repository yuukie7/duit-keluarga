// @ts-nocheck
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
const RESEND_API_KEY = Deno.env.get("RESEND_API_KEY") ?? "";
const FROM_EMAIL =
  Deno.env.get("REPORT_FROM_EMAIL") ?? "DuitKeluarga <onboarding@resend.dev>";

const supabase = createClient(SUPABASE_URL, SERVICE_ROLE_KEY);

function formatRupiah(amount) {
  const sign = amount < 0 ? "-" : "";
  return sign + "Rp " + Math.round(Math.abs(amount)).toLocaleString("id-ID");
}

function escapeHtml(value) {
  return String(value)
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#39;");
}

function getCategoryName(cat) {
  if (!cat) return "Lain-lain";
  if (Array.isArray(cat)) {
    return cat[0]?.name ?? "Lain-lain";
  }
  return cat.name ?? "Lain-lain";
}

function getMonthRange(year, month) {
  let start;
  let end;

  if (
    typeof year === "number" &&
    typeof month === "number" &&
    month >= 1 &&
    month <= 12
  ) {
    start = new Date(Date.UTC(year, month - 1, 1));
    end = new Date(Date.UTC(year, month, 0));
  } else {
    const now = new Date();
    end = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), 0));
    start = new Date(Date.UTC(end.getUTCFullYear(), end.getUTCMonth(), 1));
  }

  const startStr = start.toISOString().substring(0, 10);
  const endStr = end.toISOString().substring(0, 10);
  const label = start.toLocaleDateString("id-ID", {
    month: "long",
    year: "numeric",
    timeZone: "UTC",
  });

  return { startStr, endStr, label };
}

async function listAllAuthEmails() {
  const emailMap = new Map();
  let page = 1;
  const perPage = 200;

  while (true) {
    const { data, error } = await supabase.auth.admin.listUsers({
      page,
      perPage,
    });
    if (error) throw error;

    const users = data.users ?? [];
    for (const u of users) {
      if (u.email) emailMap.set(u.id, u.email);
    }
    if (users.length < perPage) break;
    page++;
  }

  return emailMap;
}

Deno.serve(async (req) => {
  try {
    if (!SUPABASE_URL || !SERVICE_ROLE_KEY || !RESEND_API_KEY) {
      throw new Error(
        "Pastikan SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, dan RESEND_API_KEY sudah dikonfigurasi.",
      );
    }

    let reqYear;
    let reqMonth;
    if (req.method === "POST") {
      try {
        const body = await req.json();
        if (body && typeof body === "object") {
          reqYear = Number.isInteger(body.year) ? body.year : undefined;
          reqMonth = Number.isInteger(body.month) ? body.month : undefined;
        }
      } catch {
        // Abaikan jika body kosong atau bukan JSON
      }
    }

    const { startStr, endStr, label } = getMonthRange(reqYear, reqMonth);

    // 1. Ambil seluruh keluarga, anggota, dan fallback email auth
    const [familiesRes, membersRes, authEmails] = await Promise.all([
      supabase.from("families").select("id, name"),
      supabase
        .from("family_members")
        .select("family_id, user_id, display_name, email, role"),
      listAllAuthEmails(),
    ]);

    if (familiesRes.error) throw familiesRes.error;
    if (membersRes.error) throw membersRes.error;

    const families = familiesRes.data ?? [];
    const membersByFamily = new Map();

    for (const m of membersRes.data ?? []) {
      const list = membersByFamily.get(m.family_id) ?? [];
      list.push(m);
      membersByFamily.set(m.family_id, list);
    }

    const results = [];

    // 2. Proses laporan per keluarga
    for (const family of families) {
      const members = membersByFamily.get(family.id) ?? [];
      const recipients = members
        .map((m) => ({
          ...m,
          resolvedEmail: m.email?.trim() || authEmails.get(m.user_id) || "",
          resolvedName:
            m.display_name?.trim() ||
            (m.email ? m.email.split("@")[0] : "Anggota"),
        }))
        .filter((m) => m.resolvedEmail.length > 0);

      if (recipients.length === 0) continue;

      const memberNameByUserId = new Map();
      for (const m of members) {
        const fallbackEmail = m.email?.trim() || authEmails.get(m.user_id) || "";
        const displayName =
          m.display_name?.trim() ||
          (fallbackEmail ? fallbackEmail.split("@")[0] : "Anggota");
        memberNameByUserId.set(m.user_id, displayName);
      }

      // Ambil transaksi & saldo aset berdasarkan family_id
      const [txRes, balRes] = await Promise.all([
        supabase
          .from("transactions")
          .select("user_id, type, amount, category:categories(name)")
          .eq("family_id", family.id)
          .eq("status", "confirmed")
          .gte("transaction_date", startStr)
          .lte("transaction_date", endStr),
        supabase
          .from("account_balances")
          .select("name, current_balance, account_group")
          .eq("family_id", family.id)
          .eq("account_group", "asset")
          .order("name", { ascending: true }),
      ]);

      if (txRes.error) throw txRes.error;
      if (balRes.error) throw balRes.error;

      const txs = txRes.data ?? [];
      const balances = balRes.data ?? [];

      let totalIncome = 0;
      let totalExpense = 0;
      const expenseByCategory = {};
      const memberStats = {};

      for (const tx of txs) {
        const amt = Number(tx.amount ?? 0);
        const memberName = memberNameByUserId.get(tx.user_id) ?? "Anggota";
        if (!memberStats[tx.user_id]) {
          memberStats[tx.user_id] = {
            name: memberName,
            count: 0,
            income: 0,
            expense: 0,
          };
        }
        memberStats[tx.user_id].count += 1;

        if (tx.type === "income") {
          totalIncome += amt;
          memberStats[tx.user_id].income += amt;
        } else if (tx.type === "expense") {
          totalExpense += amt;
          memberStats[tx.user_id].expense += amt;
          const catName = getCategoryName(tx.category);
          expenseByCategory[catName] = (expenseByCategory[catName] ?? 0) + amt;
        }
      }

      const totalBalance = balances.reduce(
        (sum, a) => sum + Number(a.current_balance ?? 0),
        0,
      );
      const netCashflow = totalIncome - totalExpense;

      const topExpenses = Object.entries(expenseByCategory)
        .sort((a, b) => b[1] - a[1])
        .slice(0, 5);

      const topRows = topExpenses.length
        ? topExpenses
            .map(
              ([cat, amt]) => `
                <tr>
                  <td style="padding:8px;border-bottom:1px solid #e2e8f0;">${escapeHtml(cat)}</td>
                  <td style="padding:8px;border-bottom:1px solid #e2e8f0;text-align:right;font-weight:600;color:#dc2626;">${formatRupiah(amt)}</td>
                </tr>`,
            )
            .join("")
        : `<tr><td colspan="2" style="padding:8px;color:#64748b;">Belum ada pengeluaran pada bulan ini.</td></tr>`;

      const balanceRows = balances.length
        ? balances
            .map(
              (a) => `
                <tr>
                  <td style="padding:8px;border-bottom:1px solid #e2e8f0;">${escapeHtml(a.name)}</td>
                  <td style="padding:8px;border-bottom:1px solid #e2e8f0;text-align:right;font-weight:600;color:#0f172a;">${formatRupiah(Number(a.current_balance ?? 0))}</td>
                </tr>`,
            )
            .join("")
        : `<tr><td colspan="2" style="padding:8px;color:#64748b;">Belum ada akun aset terdaftar.</td></tr>`;

      const memberList = Object.values(memberStats).sort(
        (a, b) => b.count - a.count,
      );
      const memberRows = memberList.length
        ? memberList
            .map(
              (m) => `
                <tr>
                  <td style="padding:8px;border-bottom:1px solid #e2e8f0;">${escapeHtml(m.name)} (${m.count} trx)</td>
                  <td style="padding:8px;border-bottom:1px solid #e2e8f0;text-align:right;color:#059669;">${formatRupiah(m.income)}</td>
                  <td style="padding:8px;border-bottom:1px solid #e2e8f0;text-align:right;color:#dc2626;">${formatRupiah(m.expense)}</td>
                </tr>`,
            )
            .join("")
        : `<tr><td colspan="3" style="padding:8px;color:#64748b;">Belum ada aktivitas pencatatan pada bulan ini.</td></tr>`;

      const safeFamilyName = escapeHtml(family.name);

      // 3. Kirim laporan keluarga yang sama ke setiap anggota
      for (const recipient of recipients) {
        const html = `
          <div style="font-family:Arial,sans-serif;max-width:580px;margin:auto;color:#0f172a;">
            <h2 style="color:#0f766e;margin-bottom:4px;">DuitKeluarga</h2>
            <p style="color:#475569;margin-top:0;">
              Laporan Bulanan <b>${safeFamilyName}</b> — <b>${escapeHtml(label)}</b>
            </p>
            <p style="font-size:13px;color:#334155;">
              Halo <b>${escapeHtml(recipient.resolvedName)}</b>, berikut ringkasan lengkap keuangan keluarga (${recipients.length} anggota):
            </p>
            <hr style="border:none;border-top:2px solid #0f766e;margin:14px 0;" />

            <table style="width:100%;border-collapse:collapse;margin-bottom:18px;">
              <tr>
                <td style="padding:10px;background:#f8fafc;border:1px solid #e2e8f0;">
                  <div style="font-size:12px;color:#64748b;">Total Saldo Keluarga</div>
                  <div style="font-size:18px;font-weight:700;color:#0f766e;">${formatRupiah(totalBalance)}</div>
                </td>
                <td style="padding:10px;background:#f8fafc;border:1px solid #e2e8f0;">
                  <div style="font-size:12px;color:#64748b;">Arus Kas Bersih</div>
                  <div style="font-size:18px;font-weight:700;color:${netCashflow >= 0 ? "#059669" : "#dc2626"};">${formatRupiah(netCashflow)}</div>
                </td>
              </tr>
              <tr>
                <td style="padding:10px;background:#f8fafc;border:1px solid #e2e8f0;">
                  <div style="font-size:12px;color:#64748b;">Total Pemasukan</div>
                  <div style="font-size:16px;font-weight:700;color:#059669;">${formatRupiah(totalIncome)}</div>
                </td>
                <td style="padding:10px;background:#f8fafc;border:1px solid #e2e8f0;">
                  <div style="font-size:12px;color:#64748b;">Total Pengeluaran</div>
                  <div style="font-size:16px;font-weight:700;color:#dc2626;">${formatRupiah(totalExpense)}</div>
                </td>
              </tr>
            </table>

            <h3 style="margin:16px 0 8px;font-size:15px;">Pengeluaran Terbesar</h3>
            <table style="width:100%;border-collapse:collapse;font-size:13px;">
              ${topRows}
            </table>

            <h3 style="margin:18px 0 8px;font-size:15px;">Ringkasan Pencatatan per Anggota</h3>
            <table style="width:100%;border-collapse:collapse;font-size:13px;">
              <thead>
                <tr style="background:#f1f5f9;">
                  <th style="padding:8px;text-align:left;border-bottom:1px solid #cbd5e1;">Anggota</th>
                  <th style="padding:8px;text-align:right;border-bottom:1px solid #cbd5e1;">Masuk</th>
                  <th style="padding:8px;text-align:right;border-bottom:1px solid #cbd5e1;">Keluar</th>
                </tr>
              </thead>
              <tbody>
                ${memberRows}
              </tbody>
            </table>

            <h3 style="margin:18px 0 8px;font-size:15px;">Saldo Akhir per Akun Aset</h3>
            <table style="width:100%;border-collapse:collapse;font-size:13px;">
              ${balanceRows}
            </table>

            <p style="font-size:12px;color:#64748b;margin-top:24px;">
              Email ini dikirim otomatis setiap tanggal 1 oleh DuitKeluarga.
              Untuk mengunduh PDF rincian transaksi lengkap, buka menu Beranda lalu tekan ikon PDF.
            </p>
          </div>
        `;

        const resendResp = await fetch("https://api.resend.com/emails", {
          method: "POST",
          headers: {
            Authorization: `Bearer ${RESEND_API_KEY}`,
            "Content-Type": "application/json",
          },
          body: JSON.stringify({
            from: FROM_EMAIL,
            to: [recipient.resolvedEmail],
            subject: `Laporan ${family.name} — ${label}`,
            html,
          }),
        });

        if (resendResp.ok) {
          results.push({
            family: family.name,
            family_id: family.id,
            email: recipient.resolvedEmail,
            role: recipient.role,
            ok: true,
          });
        } else {
          results.push({
            family: family.name,
            family_id: family.id,
            email: recipient.resolvedEmail,
            role: recipient.role,
            ok: false,
            error: await resendResp.text(),
          });
        }

        // Jeda singkat antar email untuk menghindari rate limit API
        await new Promise((resolve) => setTimeout(resolve, 600));
      }
    }

    return new Response(
      JSON.stringify({
        success: true,
        period: label,
        date_range: { start: startStr, end: endStr },
        total_sent: results.filter((r) => r.ok).length,
        total_failed: results.filter((r) => !r.ok).length,
        results,
      }),
      { headers: { "Content-Type": "application/json" } },
    );
  } catch (err) {
    return new Response(
      JSON.stringify({ success: false, error: err?.message ?? JSON.stringify(err), code: err?.code ?? null, details: err?.details ?? null, hint: err?.hint ?? null }),
      {
        status: 500,
        headers: { "Content-Type": "application/json" },
      },
    );
  }
});


