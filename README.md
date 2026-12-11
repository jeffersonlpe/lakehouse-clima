# Lakehouse de clima — Relatório Executivo e Técnico (2025)

Um lakehouse completo no Databricks, da API até a Gold, com Job versionado
em bundle e tudo versionado no GitHub.

**Recorte e transparência metodológica:** dados reais de 2025, 1º de janeiro a
31 de dezembro, **1.095 dias** (365 por cidade) nas três cidades, com as
variáveis diárias da Open-Meteo. Sem chave de API, sem cadastro.

## Resumo em números

| Indicador | Valor |
|---|---|
| Dias reconciliados (2025) | **1.095** |
| Arquivos na landing | **36/36 = 100%** (12 meses x 3 cidades) |
| Bronze → Silver → Gold | **1.095 linhas, retenção 100%** |
| Idempotência & Qualidade | **0 / 0 linhas** (segundo MERGE: 0; DQ: 0 violações) |
| Job | **8/8 tasks verdes** |
| Dias extremos (Gold) | **246** |

## A pergunta

**Como variam temperatura e chuva entre cidades brasileiras ao longo do tempo?**

Três cidades (São Paulo, Rio de Janeiro e Belo Horizonte), um ano inteiro
(2025), um dia por linha. A Gold responde em dois níveis: o mês (como foi cada
mês em cada cidade) e o dia extremo (quais dias foram de calor ou chuva forte).

## A API

**Open-Meteo — API de clima histórico** (`archive-api.open-meteo.com/v1/archive`).

- Sem chave, sem cadastro, sem segredo para guardar.
- Resposta em JSON, com os dias em arrays paralelos dentro de `daily`.
- Variáveis pedidas: `temperature_2m_max`, `temperature_2m_min`,
  `temperature_2m_mean`, `precipitation_sum`, `wind_speed_10m_max`.
- Limite: um pedido por mês, por cidade — 36 pedidos no total, bem abaixo
  de qualquer cota do Free Edition.
- Volume: 365 dias x 3 cidades = **1.095 linhas**.
- Documentação lida antes de escrever o código:
  `https://open-meteo.com/en/docs/historical-weather-api`
  (endpoint `/v1/archive`, `daily` exige `timezone`, datas em `yyyy-mm-dd`).

## 01 · Arquitetura & Engenharia

### Arquitetura Medallion no Unity Catalog (`clima`)

Todo o fluxo é declarado como código via **Databricks Asset Bundles**
(`databricks.yml`), com compute serverless.

**Landing + Bronze** — 1 notebook de extração (`01_extract_api.py`) e
1 notebook parametrizado de Bronze (`02_bronze.py`, widget `cidade`),
snapshots por mês conferidos contra a API (365 dias por cidade) e Auto Loader
com checkpoint.

**Silver (`silver.clima_diario`)** — Contrato explícito com colunas comentadas,
grão de 1 linha por cidade por dia, 4 regras de data quality e `MERGE`
idempotente por `(cidade, data)` com versão `ingestao_em`.

**Gold (2 tabelas SQL)** — `clima_mensal_por_cidade` (36 linhas:
12 meses x 3 cidades) e `dias_extremos_por_cidade`
(calor: máxima a partir de 30 °C; chuva forte: a partir de 20 mm),
com conferência conjunta contra a Silver.

### O desenho das camadas

```
API Open-Meteo
  │  01_extract_api.py — um pedido por mês, por cidade
  ▼
landing (volume)          /Volumes/clima/bronze/landing/clima/
                          cidade=<cidade>/ano=2025/mes=<mm>/dados.json
                          36 arquivos (12 meses x 3 cidades)
  │  02_bronze.py — Auto Loader, um notebook só, widget cidade
  ▼
bronze                    clima.bronze.clima_sao_paulo
                          clima.bronze.clima_rio_de_janeiro
                          clima.bronze.clima_belo_horizonte
                          (dado cru, só com ingestao_em e arquivo_origem)
  │  03_silver.sql — explode, tipa, qualidade, MERGE
  ▼
silver                    clima.silver.clima_diario
                          (1 linha por cidade por dia — 1.095 linhas)
  │  04_gold.sql — SQL simples
  ▼
gold                      clima.gold.clima_mensal_por_cidade (36 linhas)
                          clima.gold.dias_extremos_por_cidade (246 linhas)
```

Catálogo próprio no Unity Catalog: `clima`, com os schemas `bronze`, `silver`
e `gold` e o volume `landing`.

### Reconciliação ponta a ponta entre camadas

| Camada | São Paulo | Rio de Janeiro | Belo Horizonte | Total | Evidência |
|---|---|---|---|---|---|
| API Open-Meteo | 365 | 365 | 365 | 1.095 | 36/36 meses conferidos antes de gravar |
| Bronze (Auto Loader) | 12 arquivos | 12 arquivos | 12 arquivos | 36 arquivos | 1 linha por arquivo/mês |
| Silver (`clima.silver.clima_diario`) | 365 | 365 | 365 | 1.095 | 0 linhas no segundo MERGE |
| Gold (`clima_mensal_por_cidade`) | 12 | 12 | 12 | 36 | Retenção 100% · chuva total igual à Silver |

## 02 · Insights de negócio & Qualidade

> **O dado de 2025, olhado antes de escrever as regras:** máxima entre
> 12,5 e 39,4 °C; mínima entre 5,4 e 27,9 °C; chuva entre 0 e 51,8 mm;
> zero dias com nulo. Os intervalos das regras têm folga de propósito.

> **Dia seco é dado bom:** 0 mm de chuva é dia sem chuva, não dado quebrado —
> por isso a regra R3 aceita 0 mm e só corta acima de 200 mm.

**Data quality nascido do dado real:** as 4 regras foram escritas a partir
dos intervalos observados em 2025, e não do palpite. Com o dado de 2025, o
esperado é **0 violações** em todas — e se aparecer alguma, ela fica contada,
não some em silêncio.

| Regra | O que verifica | O que acontece com quem viola |
|---|---|---|
| R1 | Chave `(cidade, data)` sem nulo e sem repetição | Sai da Silver (chave repetida quebraria o MERGE) |
| R2 | Temperatura entre -10 e 45 °C, máxima >= mínima, média entre mínima e máxima | Sai da Silver |
| R3 | Precipitação entre 0 e 200 mm (0 mm é dia seco: dado bom, fica) | Sai da Silver |
| R4 | Data dentro de 2025 e não no futuro | Sai da Silver |

## As decisões (e por quê)

| Decisão | Escolha | Por quê |
|---|---|---|
| **Grão da Silver** | Uma linha por cidade por dia | É o menor grão que a API entrega e o que a pergunta precisa: dá para agregar por mês, por cidade e por dia extremo sem perder nada. |
| **Chave do MERGE** | `(cidade, data)` | Estável: a API devolve um registro por dia, e a data de um dia nunca muda. |
| **Versão do MERGE** | `ingestao_em` (hora em que a linha chegou na Bronze) | A API não tem campo de última atualização. A versão é a ingestão: se o dia for extraído de novo, chega com `ingestao_em` maior e o MERGE atualiza; se for a mesma ingestão, nada muda. |
| **Escopo** | Só 2025, só as 3 cidades, só as 5 variáveis diárias | A pergunta é sobre 2025 nessas cidades. Nada de outros anos ou fontes entra na Silver. |
| **Fatia da Bronze** | `cidade` (widget) | É o jeito natural de fatiar esta API, e vira o parâmetro da Bronze: a landing lida e a tabela criada saem do widget. |
| **Bronze por fonte** | Uma tabela por cidade | Cada origem gera sua Bronze; a união só acontece na Silver, com a coluna `fonte` marcando a origem. |
| **Data quality** | Linha que viola sai da Silver; o Job não falha | Valor quebrado da grade de reanálise não é dia quente de verdade. As excluídas ficam contadas na conferência. |

## 03 · Dashboard

Dashboard no Databricks com as tabelas Gold: gráfico de linha da temperatura
média mensal por cidade, gráfico de barras da chuva total mensal por cidade
e tabela dos dias extremos por cidade e tipo. Tabelas de origem:
`clima.gold.clima_mensal_por_cidade` e `clima.gold.dias_extremos_por_cidade`.
Definição versionada em `clima_por_cidade.lvdash.json`, registrada no
`databricks.yml`.

Também há uma versão em site estático (`index.html` + dados exportados em
JSON), com os mesmos gráficos e tabela, para quem não tem acesso ao Databricks.
O site está publicado em: https://jeffersonlpe.github.io/lakehouse-clima/

Para abrir localmente, execute `python -m http.server 8000` na raiz do projeto
e acesse `http://localhost:8000`. O site lê o snapshot `dashboard_data.json`;
não consulta o Databricks em tempo de execução.

## 04 · Evidências operacionais (Databricks Jobs & Delta Lake)

### Execução completa 8/8 verde e idempotência provada

Execução final [`run_id = 185843414418526`](https://dbc-28027f4a-8482.cloud.databricks.com/jobs/892643799772514/runs/185843414418526?o=7474646796682740)
(11/12/2026, 01:51:46–01:53:39, `1m 53s`, 8/8 `Succeeded`), com Bronze
em paralelo, Silver e Gold encadeadas pelo `depends_on`.

**Lista das 8 tasks verdes:** `extract_sao_paulo`, `extract_rio_de_janeiro`,
`extract_belo_horizonte`, `bronze_sao_paulo`, `bronze_rio_de_janeiro`,
`bronze_belo_horizonte`, `silver`, `gold`.

**Reconciliação dos dias extremos:** 246 linhas na Gold e 246 na Silver;
`contagens_batem = true`.

## 05 · Limitações conhecidas

- **Recorte de dados:** só 2025 e só as 3 cidades; nada de outros anos
  ou fontes entra na Silver.
- **Sem ML:** não há modelo neste projeto — a pergunta é descritiva
  (temperatura e chuva por mês e por dia extremo) e as 2 tabelas Gold
  respondem a ela sem modelo.
- **Versão do MERGE:** como a API não tem campo de última atualização,
  a versão é `ingestao_em`; uma re-extração do mesmo dia gera uma versão
  nova, e o segundo MERGE da mesma ingestão mexe em 0 linhas.
- **Bronze sem a coluna `cidade`:** o Auto Loader só manteve `mes` como
  coluna de partição, e o `daily` chegou como STRING — a Silver corrige
  isso com literal por cidade e `FROM_JSON` (ver "Onde travou" abaixo).

## Como rodar

### Pré-requisitos

- Conta no **Databricks Free Edition criada com e-mail do Google**.
- **Databricks CLI** instalado no PC (`databricks --version` para conferir).
- **VS Code com o Copilot**: é ele que vai rodar os
  comandos abaixo no seu PC e falar com o seu Databricks.
- Conta no **GitHub** (o repositório tem que ser **público**).

### 1. Clonar e entrar no projeto (no VS Code)

```bash
git clone https://github.com/jeffersonlpe/lakehouse-clima.git
cd lakehouse-clima
```

### 2. Ligar o CLI ao seu workspace (só na primeira vez)

```bash
databricks auth login --host https://dbc-28027f4a-8482.cloud.databricks.com --profile dev
```

### 3. Validar e fazer o deploy do bundle

```bash
databricks bundle validate -t dev
databricks bundle deploy -t dev
```

O deploy sobe os notebooks e cria o Job `lakehouse-clima` no seu workspace.

### 4. Rodar o Job

```bash
databricks bundle run lakehouse_clima -t dev
```

Ou, na interface do Databricks: Workflows > `lakehouse-clima` > Run now.
A ordem é garantida pelo `depends_on`: extração -> Bronze -> Silver -> Gold.
No fim, todas as tasks têm que estar verdes.

### 5. Conferir

Rode os notebooks na ordem e anote os números: landing (365 dias por
cidade), Bronze (12 linhas por tabela), Silver (1.095 linhas),
segundo MERGE (0 linhas), Gold (chuva total igual à Silver).

### Alternativa sem VS Code

Dá para fazer tudo pela interface do Databricks: crie uma **Git Folder**
apontando para o repositório, importe os notebooks e rode um por um na ordem
(01, 02 com cada cidade no widget, 03, 04). O Job pode ser criado em
Workflows seguindo o `databricks.yml` — mas o caminho do bundle é o que
deixa o Job versionado no git.

## Estrutura do repositório

```
lakehouse-clima/
├── README.md                    # este arquivo
├── databricks.yml               # bundle + Job (tasks, parâmetros, depends_on)
├── index.html                   # site estático do dashboard
├── dashboard_data.json          # snapshot exportado das tabelas Gold
├── dashboards/
│   └── clima_por_cidade.lvdash.json # dashboard Databricks versionado
├── .gitignore                   # .databricks/ e segredos fora do git
└── notebooks/
    ├── 01_extract_api.py        # API -> landing (com conferência)
    ├── 02_bronze.py             # landing -> Bronze (Auto Loader, parametrizado)
    ├── 03_silver.sql            # Bronze -> Silver (contrato, DQ, MERGE)
    └── 04_gold.sql              # Silver -> Gold (2 tabelas, SQL simples)
```

## Onde travou (e o que foi feito)

- **Silver falhou 2 vezes:** 1) a Bronze não tinha a coluna `cidade`
  (só `mes` como partição) — corrigido com literal por cidade na Silver;
  2) o `daily` chegou na Bronze como STRING — corrigido com `FROM_JSON`.
- **Timeout da API no extract de Belo Horizonte:** resolvido na nova
  tentativa do Job.
- **`databricks.yml` inicial:** tinha o host placeholder e um campo
  `environment` inválido — corrigidos para o workspace
  `dbc-28027f4a-8482.cloud.databricks.com`.

## Onde pode travar (e o que fazer)

- **HTTP 429 da API:** é o limite da Open-Meteo. O notebook 01 já espera
  10 segundos e tenta de novo, até 3 vezes. Se persistir, espere um pouco
  e rode só a task da cidade que faltou.
- **HTTP 400 da API:** é pedido errado (data ou variável). Não adianta
  tentar de novo: confira os parâmetros no notebook 01.
- **Auto Loader sem arquivo novo:** se a Bronze vier vazia, confira se a
  extração gravou em `cidade=<cidade>/ano=2025/mes=<mm>` — o caminho tem
  que ser exatamente esse, com `cidade=` e `ano=` e `mes=`.
- **MERGE com erro de chave duplicada:** alguma linha passou com chave
  repetida. Rode as regras de qualidade do notebook 03 e veja a R1.
- **Deploy com erro de host:** confira o `host` no `databricks.yml` e o
  perfil do CLI (`databricks auth login --profile dev`).
- **`.databricks/` no git:** não pode ir. O `.gitignore` já cobre; se já
  foi, apague do repositório com `git rm -r --cached .databricks`.
