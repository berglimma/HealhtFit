# Campanha Natal 2026 — vouchers + Desafio Cardio

Distribuição a partir de **06/12/2026**. Códigos reais ficam só nos arquivos `courtesy-vouchers-*.local.{md,csv}` (gitignored).

## Lotes gerados (TestFlight / cortesia Firebase)

| Lote | Uso | Dias | Códigos/plano | Arquivo local |
|------|-----|------|---------------|---------------|
| `natal-7d-2026` | Presente Natal / marketing | 7 | 20 | `courtesy-vouchers-natal-7d.local.*` |
| `teste-17d-2026` | Testes internos / QA | 17 | 15 | `courtesy-vouchers-teste-17d.local.*` |
| `desafio-natal-30d-2026` | Prêmio do Desafio Cardio | 30 | 40 | `courtesy-vouchers-desafio-natal-30d.local.*` |

Planos em cada lote: `basic`, `fit`, `ai`, `complete`.

## Como distribuir

### 7 dias (Natal)
- Enviar **1 código Completo** por pessoa (ou o plano que fizer sentido).
- TestFlight: Perfil → Meu plano → **Tenho um código de cortesia**.
- App Store production: gerar **Offer Codes** equivalentes (7 dias / 1 semana) no ASC — não reutilizar os códigos Firebase.

### 17 dias (testes)
- Uso interno apenas (equipe, beta testers).
- Preferir TestFlight + cortesia Firebase.

### 30 dias (prêmio do desafio)
- Entregar só a quem completar o **Desafio Cardio de Natal** no app (meta: 8 sessões de cardio entre 06/12 e 25/12/2026).
- No Dashboard o card guia o resgate (App Store Offer Code ou cortesia TestFlight).
- Em production: Offer Codes de 1 mês no Completo; em TestFlight: códigos do lote `desafio-natal-30d-2026`.

## Seed no Firestore (TestFlight)

Na pasta `functions`, com Service Account / `COURTESY_SEED_KEY`:

```bash
cd functions

node scripts/seed-courtesy-vouchers.cjs \
  --from-csv ../HealthFit/AppStore/courtesy-vouchers-natal-7d.local.csv

node scripts/seed-courtesy-vouchers.cjs \
  --from-csv ../HealthFit/AppStore/courtesy-vouchers-teste-17d.local.csv

node scripts/seed-courtesy-vouchers.cjs \
  --from-csv ../HealthFit/AppStore/courtesy-vouchers-desafio-natal-30d.local.csv
```

Requer `GOOGLE_APPLICATION_CREDENTIALS` ou `functions/serviceAccountKey.json`.  
O CSV já traz `durationDays` e `batchId` por linha; o seed é idempotente por código.

## App (iOS + Android)

- Card: `ChristmasCardioChallengeCard` no Dashboard/Início (06–25/12/2026), com foto de clima natalino.
- Meta: **20 dias** (1 cardio/dia de 06 a 25/12; dias únicos).
- Conta corrida, caminhada, bike, natação, remo, esportes aquáticos e títulos de cardio.
- Android usa sessões `ConstancyStore` com `kind=cardio` (e títulos de cardio).
- Prêmio **não** desbloqueia IAP localmente (Guideline 3.1.1) — só via Offer Code / cortesia TestFlight.

## Checklist ASC (production)

- [ ] Offer Codes 7 dias (Completo) para Natal
- [ ] Offer Codes ~1 mês (Completo) para vencedores do desafio
- [ ] Seed Firestore dos 3 lotes para TestFlight
- [ ] Não commitar `*.local.md` / `*.local.csv`
