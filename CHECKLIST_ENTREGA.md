# Checklist de entrega — projeto final (entrega até 11/12)

Preencha com os números que saíram da sua execução. Os valores em
"esperado" são os que o dado de 2025 tem que dar; se sair diferente,
anote o que saiu e investigue antes de enviar.

## Repositório

- Link do repositório (público): ________________________________________
- API escolhida: Open-Meteo — clima histórico (`archive-api.open-meteo.com/v1/archive`)
- Pergunta: Como variam temperatura e chuva entre cidades brasileiras ao longo do tempo?
- Cidades: São Paulo, Rio de Janeiro, Belo Horizonte — ano: 2025

## Conferências de cada camada

| Conferência | Esperado | O que saiu |
|---|---|---|
| Landing contra a API — dias extraídos em São Paulo | 365 | |
| Landing contra a API — dias extraídos no Rio de Janeiro | 365 | |
| Landing contra a API — dias extraídos em Belo Horizonte | 365 | |
| Bronze — linhas em `clima.bronze.clima_sao_paulo` | 12 (um arquivo por mês) | |
| Bronze — linhas em `clima.bronze.clima_rio_de_janeiro` | 12 | |
| Bronze — linhas em `clima.bronze.clima_belo_horizonte` | 12 | |
| Silver contra a Bronze — linhas em `clima.silver.clima_diario` | 1.095 (365 x 3) | |
| Silver — dias por cidade | 365 / 365 / 365 | |
| Gold contra a Silver — chuva total mensal = chuva total diária | iguais | |
| Gold — linhas em `clima.gold.clima_mensal_por_cidade` | 36 (12 meses x 3) | |

## Idempotência

- Segundo MERGE do notebook 03 — linhas mexidas: esperado **0**. O que saiu: ____

## Regras de data quality (notebook 03)

| Regra | Linhas violando (esperado) | Linhas violando (o que saiu) | O que o notebook faz com elas |
|---|---|---|---|
| R1 — chave sem nulo e sem repetição | 0 | | Saem da Silver |
| R2 — temperatura entre -10 e 45 °C, máxima >= mínima | 0 | | Saem da Silver |
| R3 — precipitação entre 0 e 200 mm | 0 | | Saem da Silver |
| R4 — data dentro de 2025 e não no futuro | 0 | | Saem da Silver |

## Job

- Print do run do Job com todas as tasks verdes: [anexar o print]
- Tasks do Job: extract (3) -> bronze (3) -> silver -> gold — total 8 tasks.
- Deploy feito com `databricks bundle deploy -t dev`: [ ] sim [ ] não

## Onde travou, se travou

- ________________________________________
- ________________________________________

## Antes de enviar

- [ ] Repositório público
- [ ] Commits ao longo do trabalho (não um só no fim)
- [ ] `databricks.yml` no repositório, com o Job
- [ ] Nenhuma chave ou segredo no repositório nem no histórico do git
- [ ] README completo (API, pergunta, camadas, decisões)
