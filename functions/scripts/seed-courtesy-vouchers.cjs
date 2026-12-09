#!/usr/bin/env node
"use strict";

/**
 * Gera vouchers de cortesia (padrão: 40×30 dias por plano) e grava no Firestore.
 *
 * Uso (na pasta functions):
 *   CODES_PER_PLAN=10 BATCH_ID=dist-10x-30d VOUCHER_OUT=courtesy-vouchers-x node scripts/seed-courtesy-vouchers.cjs --local-only
 *   node scripts/seed-courtesy-vouchers.cjs --from-csv ../HealthFit/AppStore/courtesy-vouchers-natal-7d.local.csv
 *   COURTESY_SEED_KEY=... npm run seed:courtesy:deploy
 *
 * Idempotente: códigos já gravados são ignorados no commit; lote existente (BATCH_ID) só reimprime.
 */

const fs = require("fs");
const path = require("path");
const crypto = require("crypto");

const PROJECT_ID = "healthfit-30d87";
const BATCH_ID = (process.env.BATCH_ID || "launch-v2-40x-30d").trim();
const DURATION_DAYS = Number(process.env.DURATION_DAYS || 30);
const CODES_PER_PLAN = Number(process.env.CODES_PER_PLAN || 40);
const FUNCTION_NAME = "seedCourtesyVouchers";
const FUNCTION_REGION = "southamerica-east1";
const ALPHABET = "ABCDEFGHJKMNPQRSTUVWXYZ23456789";

function resolveCourtesySeedKey() {
  return (process.env.COURTESY_SEED_KEY || "").trim();
}
const PLANS = [
  {id: "basic", prefix: "BASIC", label: "Básico"},
  {id: "fit", prefix: "FIT", label: "Fit"},
  {id: "ai", prefix: "AI", label: "IA Plus"},
  {id: "complete", prefix: "COMPLETE", label: "Completo"},
];

function randomSuffix(length = 6) {
  const bytes = crypto.randomBytes(length);
  let out = "";
  for (let i = 0; i < length; i++) {
    out += ALPHABET[bytes[i] % ALPHABET.length];
  }
  return out;
}

function makeCode(prefix) {
  return `HF-${prefix}-${randomSuffix()}`;
}

function repoRoot() {
  return path.resolve(__dirname, "..", "..");
}

function writeLocalLists(grouped, outBase = "courtesy-vouchers.local") {
  const dir = path.join(repoRoot(), "HealthFit", "AppStore");
  fs.mkdirSync(dir, {recursive: true});

  const lines = [
    `# Vouchers de cortesia HealthFit — ${DURATION_DAYS} dias`,
    "",
    "Uso interno. **Não publique** este arquivo (está no .gitignore).",
    "Cada código é de **uso único**. Resgate: Perfil → Meu plano → Tenho um código de cortesia (TestFlight/Debug).",
    "Na App Store use Offer Codes da Apple.",
    "",
    `Lote: ${BATCH_ID}`,
    `Validade do brinde após o resgate: ${DURATION_DAYS} dias`,
    `Quantidade por plano: ${CODES_PER_PLAN}`,
    `Gerado em: ${new Date().toISOString()}`,
    "",
  ];

  const csv = ["plan,code,durationDays,batchId"];

  for (const plan of PLANS) {
    const codes = grouped[plan.id] || [];
    lines.push(`## ${plan.label} (${plan.id}) — ${codes.length} códigos`);
    lines.push("");
    for (const code of codes) {
      lines.push(`- \`${code}\``);
      csv.push(`${plan.id},${code},${DURATION_DAYS},${BATCH_ID}`);
    }
    lines.push("");
  }

  const mdPath = path.join(dir, `${outBase}.md`);
  const csvPath = path.join(dir, `${outBase}.csv`);
  fs.writeFileSync(mdPath, lines.join("\n"), "utf8");
  fs.writeFileSync(csvPath, csv.join("\n") + "\n", "utf8");
  return {mdPath, csvPath};
}

function generateNewGrouped() {
  const grouped = Object.fromEntries(PLANS.map((p) => [p.id, []]));
  const used = new Set();
  for (const plan of PLANS) {
    while (grouped[plan.id].length < CODES_PER_PLAN) {
      const code = makeCode(plan.prefix);
      if (used.has(code)) continue;
      used.add(code);
      grouped[plan.id].push(code);
    }
  }
  return grouped;
}

function docsFromGrouped(grouped) {
  const docs = [];
  for (const plan of PLANS) {
    for (const code of grouped[plan.id] || []) {
      docs.push({
        code,
        plan: plan.id,
        durationDays: DURATION_DAYS,
        batchId: BATCH_ID,
        redeemedBy: null,
        redeemedAt: null,
      });
    }
  }
  return docs;
}

function initializeFirebaseAdmin() {
  const {initializeApp, applicationDefault, cert} = require("firebase-admin/app");
  const serviceAccountPath =
    process.env.GOOGLE_APPLICATION_CREDENTIALS ||
    path.join(__dirname, "..", "serviceAccountKey.json");

  if (serviceAccountPath && fs.existsSync(serviceAccountPath)) {
    const serviceAccount = JSON.parse(fs.readFileSync(serviceAccountPath, "utf8"));
    initializeApp({
      credential: cert(serviceAccount),
      projectId: PROJECT_ID,
    });
    console.log(`Firebase Admin: service account (${path.basename(serviceAccountPath)})`);
    return;
  }

  initializeApp({
    credential: applicationDefault(),
    projectId: PROJECT_ID,
  });
  console.log("Firebase Admin: Application Default Credentials");
}

const {execSync} = require("child_process");

async function deployViaCloudFunction(csvPath) {
  const seedKey = resolveCourtesySeedKey();
  if (!seedKey) {
    throw new Error("Defina COURTESY_SEED_KEY no ambiente — não versionar no git.");
  }
  const vouchers = parseLocalCsv(csvPath);
  if (vouchers.length === 0) {
    throw new Error(`CSV vazio ou ausente: ${csvPath}`);
  }

  console.log(`==> Build + deploy ${FUNCTION_NAME} (${vouchers.length} vouchers)...`);
  execSync("npm run build", {stdio: "inherit", cwd: path.join(__dirname, "..")});
  try {
    execSync(
      `firebase deploy --only functions:${FUNCTION_NAME} --project ${PROJECT_ID} --non-interactive`,
      {stdio: "inherit", cwd: path.join(repoRoot())}
    );
  } catch (error) {
    // Deploy can succeed but exit 1 on artifact cleanup policy prompt in new regions.
    console.warn("Deploy command exited non-zero; continuing if function URL responds...");
  }

  const url = `https://${FUNCTION_REGION}-${PROJECT_ID}.cloudfunctions.net/${FUNCTION_NAME}`;
  console.log(`==> POST ${url}`);

  const response = await fetch(url, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "x-healthfit-seed-key": seedKey,
    },
    body: JSON.stringify({vouchers}),
  });

  const text = await response.text();
  let body;
  try {
    body = JSON.parse(text);
  } catch {
    body = {raw: text};
  }

  if (!response.ok) {
    throw new Error(`Seed HTTP ${response.status}: ${text}`);
  }

  console.log(`OK: ${JSON.stringify(body)}`);
  return body;
}

function resolveCsvPath(dir) {
  const fromArgIdx = process.argv.indexOf("--from-csv");
  if (fromArgIdx >= 0 && process.argv[fromArgIdx + 1]) {
    return path.resolve(process.argv[fromArgIdx + 1]);
  }
  if (process.env.CSV_PATH) {
    return path.resolve(process.env.CSV_PATH);
  }
  return path.join(dir, "courtesy-vouchers.local.csv");
}

async function main() {
  const localOnly = process.argv.includes("--local-only");
  const deploy = process.argv.includes("--deploy");
  const dir = path.join(repoRoot(), "HealthFit", "AppStore");
  const csvPath = resolveCsvPath(dir);

  if (deploy) {
    await deployViaCloudFunction(csvPath);
    return;
  }

  if (localOnly) {
    const outName = process.env.VOUCHER_OUT || "courtesy-vouchers.local";
    const grouped = generateNewGrouped();
    const paths = writeLocalLists(grouped, outName);
    console.log(`Gerados ${CODES_PER_PLAN * PLANS.length} códigos locais (sem Firestore).`);
    console.log(`Lote: ${BATCH_ID} · ${DURATION_DAYS} dias · ${CODES_PER_PLAN}/plano`);
    console.log(paths.mdPath);
    console.log(paths.csvPath);
    return;
  }

  initializeFirebaseAdmin();
  const {getFirestore} = require("firebase-admin/firestore");
  const db = getFirestore();

  // Seed direto de um CSV de lote (ex.: --from-csv …/courtesy-vouchers-natal-7d.local.csv).
  // Não reescreve os arquivos locais — só sobe o que já foi gerado.
  if (process.argv.includes("--from-csv") || process.env.CSV_PATH) {
    if (!fs.existsSync(csvPath)) {
      throw new Error(`CSV não encontrado: ${csvPath}`);
    }
    const parsed = parseLocalCsv(csvPath);
    if (parsed.length === 0) {
      throw new Error(`CSV vazio: ${csvPath}`);
    }
    await commitVouchers(db, parsed);
    const durationHint = parsed[0]?.durationDays || DURATION_DAYS;
    const batchHint = parsed[0]?.batchId || BATCH_ID;
    console.log(
      `Enviados ${parsed.length} códigos do CSV (${batchHint}, ${durationHint}d) para o Firestore.`
    );
    console.log(csvPath);
    return;
  }

  const existingSnap = await db
    .collection("courtesyVouchers")
    .where("batchId", "==", BATCH_ID)
    .get();

  const grouped = Object.fromEntries(PLANS.map((p) => [p.id, []]));

  if (!existingSnap.empty) {
    for (const doc of existingSnap.docs) {
      const plan = doc.data().plan;
      if (grouped[plan]) grouped[plan].push(doc.id);
    }
    for (const plan of PLANS) {
      grouped[plan.id].sort();
    }
    const paths = writeLocalLists(grouped);
    console.log(
      `Lote ${BATCH_ID} já existe (${existingSnap.size} códigos). Listas atualizadas.`
    );
    console.log(paths.mdPath);
    console.log(paths.csvPath);
    return;
  }

  if (fs.existsSync(csvPath)) {
    const parsed = parseLocalCsv(csvPath);
    if (parsed.length > 0) {
      await commitVouchers(db, parsed);
      const fromFile = Object.fromEntries(PLANS.map((p) => [p.id, []]));
      for (const item of parsed) {
        if (fromFile[item.plan]) fromFile[item.plan].push(item.code);
      }
      const paths = writeLocalLists(fromFile);
      console.log(`Enviados ${parsed.length} códigos do CSV local para o Firestore.`);
      console.log(paths.mdPath);
      return;
    }
  }

  const fresh = generateNewGrouped();
  const docs = docsFromGrouped(fresh);
  writeLocalLists(fresh);
  await commitVouchers(db, docs);
  console.log(`Gravados ${docs.length} vouchers no Firestore (${PROJECT_ID}).`);
}

function parseLocalCsv(csvPath) {
  const text = fs.readFileSync(csvPath, "utf8").trim();
  const lines = text.split(/\r?\n/).slice(1);
  const docs = [];
  for (const line of lines) {
    const parts = line.split(",");
    const plan = (parts[0] || "").trim();
    const code = (parts[1] || "").trim();
    if (!plan || !code) continue;
    const durationFromCsv = Number(parts[2]);
    const batchFromCsv = (parts[3] || "").trim();
    docs.push({
      code,
      plan,
      durationDays: Number.isFinite(durationFromCsv) && durationFromCsv > 0
        ? durationFromCsv
        : DURATION_DAYS,
      batchId: batchFromCsv || BATCH_ID,
      redeemedBy: null,
      redeemedAt: null,
    });
  }
  return docs;
}

async function commitVouchers(db, docs) {
  const {FieldValue} = require("firebase-admin/firestore");
  let written = 0;
  let skipped = 0;
  const now = FieldValue.serverTimestamp();

  for (let i = 0; i < docs.length; i += 400) {
    const slice = docs.slice(i, i + 400);
    const refs = slice.map((item) => db.collection("courtesyVouchers").doc(item.code));
    const snaps = await db.getAll(...refs);
    const batch = db.batch();
    let batchWrites = 0;

    for (let j = 0; j < slice.length; j++) {
      if (snaps[j].exists) {
        skipped++;
        continue;
      }
      batch.set(refs[j], {
        ...slice[j],
        createdAt: now,
      });
      batchWrites++;
    }

    if (batchWrites > 0) {
      await batch.commit();
      written += batchWrites;
    }
  }

  return {written, skipped};
}

main().catch((error) => {
  const message = String(error && error.message ? error.message : error);
  if (message.includes("default credentials") || message.includes("Could not load the default credentials")) {
    console.error("Falta credencial do Firebase.");
    console.error("");
    console.error("Use o deploy via Firebase CLI (sem gcloud):");
    console.error("  cd functions && npm run seed:courtesy:deploy");
    console.error("");
    console.error("Ou baixe uma service account em:");
    console.error("  https://console.firebase.google.com/project/healthfit-30d87/settings/serviceaccounts/adminsdk");
    console.error("  Salve como functions/serviceAccountKey.json e rode npm run seed:courtesy");
  } else {
    console.error(error);
  }
  process.exit(1);
});
