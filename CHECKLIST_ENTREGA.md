# Checklist de entrega — projeto final (atualizado em 11/12/2026)

Resultados da execução final do Job: `run_id = 185843414418526`,
concluída com sucesso em 11/12/2026.

## Repositório

- Link do repositório (público): https://github.com/jeffersonlpe/lakehouse-clima
- Git Folder no Databricks: `/Workspace/Users/jeffersonlper@gmail.com/lakehouse-clima` (branch `main`)
- API escolhida: Open-Meteo — clima histórico (`archive-api.open-meteo.com/v1/archive`)
- Pergunta: Como variam temperatura e chuva entre cidades brasileiras ao longo do tempo?
- Cidades: São Paulo, Rio de Janeiro, Belo Horizonte — ano: 2025

## Conferências de cada camada

| Conferência | Esperado | O que saiu |
|---|---|---|
| Landing contra a API — dias extraídos em São Paulo | 365 | 365 |
| Landing contra a API — dias extraídos no Rio de Janeiro | 365 | 365 |
| Landing contra a API — dias extraídos em Belo Horizonte | 365 | 365 |
| Bronze — linhas em `clima.bronze.clima_sao_paulo` | 12 (um arquivo por mês) | 12 |
| Bronze — linhas em `clima.bronze.clima_rio_de_janeiro` | 12 | 12 |
| Bronze — linhas em `clima.bronze.clima_belo_horizonte` | 12 | 12 |
| Silver contra a Bronze — linhas em `clima.silver.clima_diario` | 1.095 (365 x 3) | 1.095 |
| Silver — dias por cidade | 365 / 365 / 365 | 365 / 365 / 365 |
| Gold contra a Silver — chuva total mensal = chuva total diária | iguais | Iguais |
| Gold — linhas em `clima.gold.clima_mensal_por_cidade` | 36 (12 meses x 3) | 36 |
| Gold de extremos — contagem Silver x Gold; contagens batem | iguais | 246 x 246; sim |

## Idempotência

- Segundo MERGE do notebook 03 — linhas mexidas: esperado **0**. O que saiu: **0**

## Regras de data quality (notebook 03)

| Regra | Linhas violando (esperado) | Linhas violando (o que saiu) | O que o notebook faz com elas |
|---|---|---|---|
| R1 — chave sem nulo e sem repetição | 0 | 0 | Saem da Silver |
| R2 — temperatura entre -10 e 45 °C, máxima >= mínima | 0 | 0 | Saem da Silver |
| R3 — precipitação entre 0 e 200 mm | 0 | 0 | Saem da Silver |
| R4 — data dentro de 2025 e não no futuro | 0 | 0 | Saem da Silver |

## Job

- Run final: [185843414418526](https://dbc-28027f4a-8482.cloud.databricks.com/jobs/892643799772514/runs/185843414418526?o=7474646796682740) — `SUCCESS`, 8/8 tasks verdes (11/12/2026, 01:51:46–01:53:39, `1m 53s`).
- Tasks do Job: extract (3) -> bronze (3) -> silver -> gold — total 8 tasks.
- Deploy feito com `databricks bundle deploy -t dev`: [x] sim [ ] não

## Onde travou, se travou

- Nas primeiras tentativas, a Silver não tinha a coluna `cidade` na Bronze e o campo `daily` chegou como STRING; corrigido com literal por cidade e `FROM_JSON`.
- Houve timeout na extração de Belo Horizonte; resolvido. A execução final terminou sem falhas.

## Antes de enviar

- [x] Repositório público
- [x] Commits ao longo do trabalho (não um só no fim)
- [x] `databricks.yml` no repositório, com o Job
- [x] Nenhuma chave ou segredo no repositório nem no histórico do git
- [x] README completo (API, pergunta, camadas, decisões)
