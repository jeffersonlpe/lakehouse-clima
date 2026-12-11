# Lakehouse de clima — da API até a Gold

Projeto final do módulo Pleno: um lakehouse completo no Databricks Free Edition,
da API até a Gold, com Job no bundle e tudo versionado no GitHub.

## A pergunta

**Como variam temperatura e chuva entre cidades brasileiras ao longo do tempo?**

Três cidades (São Paulo, Rio de Janeiro e Belo Horizonte), um ano inteiro
(2025), um dia por linha. A Gold responde em dois níveis: o mês (como foi cada
mês em cada cidade) e o dia extremo (quais dias foram de calor ou chuva forte).

## A API

**Open-Meteo — API de clima histórico** (`archive-api.open-meteo.com/v1/archive`).

- Sem chave, sem cadastro, sem segredo para guardar. Por isso o requisito 10
  do desafio (não vazar chave) está cumprido por construção: não há chave.
- Resposta em JSON, com os dias em arrays paralelos dentro de `daily`.
- Variáveis pedidas: `temperature_2m_max`, `temperature_2m_min`,
  `temperature_2m_mean`, `precipitation_sum`, `wind_speed_10m_max`.
- Limite: um pedido por mês, por cidade — 36 pedidos no total, bem abaixo
  de qualquer cota do Free Edition.
- Volume: 365 dias x 3 cidades = **1.095 linhas**. Milhares, como pede o
  desafio. Milhões, não.
- Documentação lida antes de escrever o código:
  `https://open-meteo.com/en/docs/historical-weather-api`
  (endpoint `/v1/archive`, `daily` exige `timezone`, datas em `yyyy-mm-dd`).

Por que não USGS nem EMSC: o desafio diz que elas não valem — o projeto é
justamente o caminho sem gabarito.

## O desenho das camadas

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
                          clima.gold.dias_extremos_por_cidade
```

Catálogo próprio no Unity Catalog: `clima`, com os schemas `bronze`, `silver`
e `gold` e o volume `landing` (requisito 1).

## As decisões (e por quê)

| Decisão | Escolha | Por quê |
|---|---|---|
| **Grão da Silver** | Uma linha por cidade por dia | É o menor grão que a API entrega e o que a pergunta precisa: dá para agregar por mês, por cidade e por dia extremo sem perder nada. |
| **Chave do MERGE** | `(cidade, data)` | Estável: a API devolve um registro por dia, e a data de um dia nunca muda. |
| **Versão do MERGE** | `ingestao_em` (hora em que a linha chegou na Bronze) | A API não tem campo de última atualização. A versão é a ingestão: se o dia for extraído de novo, chega com `ingestao_em` maior e o MERGE atualiza; se for a mesma ingestão, nada muda. |
| **Escopo** | Só 2025, só as 3 cidades, só as 5 variáveis diárias | A pergunta é sobre 2025 nessas cidades. Nada de outros anos ou fontes entra na Silver. |
| **Fatia da Bronze** | `cidade` (widget) | É o jeito natural de fatiar esta API, e vira o parâmetro da Bronze: a landing lida e a tabela criada saem do widget. |
| **Bronze por fonte** | Uma tabela por cidade | Como na aula 3: cada origem gera sua Bronze; a união só acontece na Silver, com a coluna `fonte` marcando a origem. |
| **Data quality** | Linha que viola sai da Silver; o Job não falha | Valor quebrado da grade de reanálise não é dia quente de verdade. As excluídas ficam contadas na conferência. |

## Data quality (regras escritas a partir do dado)

Antes de escrever as regras, conferi o dado de 2025 inteiro nas três cidades:
máxima entre 12,5 e 39,4 °C; mínima entre 5,4 e 27,9 °C; chuva entre 0 e
51,8 mm; zero dias com nulo. Os intervalos têm folga de propósito.

| Regra | O que verifica | O que acontece com quem viola |
|---|---|---|
| R1 | Chave `(cidade, data)` sem nulo e sem repetição | Sai da Silver (chave repetida quebraria o MERGE) |
| R2 | Temperatura entre -10 e 45 °C, máxima >= mínima, média entre mínima e máxima | Sai da Silver |
| R3 | Precipitação entre 0 e 200 mm (0 mm é dia seco: dado bom, fica) | Sai da Silver |
| R4 | Data dentro de 2025 e não no futuro | Sai da Silver |

Cada regra mostra quantas linhas a violam, no notebook 03. Com o dado de
2025, o esperado é **0 violações** em todas — e se aparecer alguma, ela fica
contada, não some em silêncio.

## Conferências e idempotência

| Camada | Conferência | Esperado |
|---|---|---|
| Landing x API | Dias devolvidos = dias do mês, em cada pedido; total do ano | 365 dias por cidade |
| Bronze | 12 linhas por tabela (um arquivo por mês) | 36 linhas no total |
| Silver x Bronze | Dias na origem = dias na Silver, por cidade | 1.095 linhas |
| Gold x Silver | Soma da chuva mensal = soma da chuva diária; dias extremos conferidos | Iguais |
| Idempotência | O segundo MERGE do notebook 03 mexe em **0 linhas** | 0 linhas |

## Como rodar

### Pré-requisitos

- Conta no **Databricks Free Edition criada com e-mail do Google** (aula 1:
  com outro e-mail, algumas rotas para a internet podem falhar).
- **Databricks CLI** instalado no PC (`databricks --version` para conferir).
- **VS Code com o Antigravity** (ou outro agente): é ele que vai rodar os
  comandos abaixo no seu PC e falar com o seu Databricks.
- Conta no **GitHub** (o repositório tem que ser **público**).

### 1. Clonar e entrar no projeto (no VS Code)

```bash
git clone https://github.com/SEU-USUARIO/lakehouse-clima.git
cd lakehouse-clima
```

### 2. Ligar o CLI ao seu workspace (só na primeira vez)

```bash
databricks auth login --host https://SEU-WORKSPACE.cloud.databricks.com --profile dev
```

Troque `SEU-WORKSPACE` pelo número do seu workspace (o que aparece na URL
quando você abre o Databricks). Faça o mesmo no `databricks.yml`, no campo
`targets.dev.workspace.host`.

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

### 5. Conferir (e preencher o checklist)

Rode os notebooks na ordem e anote os números em `CHECKLIST_ENTREGA.md`:
landing (365 dias por cidade), Bronze (12 linhas por tabela), Silver
(1.095 linhas), segundo MERGE (0 linhas), Gold (chuva total igual à Silver).

### Alternativa sem VS Code

Dá para fazer tudo pela interface do Databricks: crie uma **Git Folder**
apontando para o repositório, importe os notebooks e rode um por um na ordem
(01, 02 com cada cidade no widget, 03, 04). O Job pode ser criado em
Workflows seguindo o `databricks.yml` — mas o caminho do bundle é o que a
aula 4 ensina, e é o que deixa o Job versionado no git.

## Estrutura do repositório

```
lakehouse-clima/
├── README.md                    # este arquivo
├── CHECKLIST_ENTREGA.md         # o que preencher para o formulário
├── databricks.yml               # bundle + Job (tasks, parâmetros, depends_on)
├── .gitignore                   # .databricks/ e segredos fora do git
└── notebooks/
    ├── 01_extract_api.py        # API -> landing (com conferência)
    ├── 02_bronze.py             # landing -> Bronze (Auto Loader, parametrizado)
    ├── 03_silver.sql            # Bronze -> Silver (contrato, DQ, MERGE)
    └── 04_gold.sql              # Silver -> Gold (2 tabelas, SQL simples)
```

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
