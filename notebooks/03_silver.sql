-- Databricks notebook source
-- MAGIC %md
-- MAGIC # 03 — Silver com contrato, data quality e MERGE
-- MAGIC
-- MAGIC **O que este notebook faz:** pega as três tabelas Bronze (uma por cidade),
-- MAGIC explode os arrays de dias, tipa cada coluna, aplica as regras de qualidade
-- MAGIC e grava tudo numa Silver só, com MERGE. É aqui que o dado fica pronto
-- MAGIC para o negócio usar.
-- MAGIC
-- MAGIC **Grão (a decisão mais importante da Silver): uma linha por cidade por dia.**
-- MAGIC Cada linha é um dia de uma cidade. Não há linha por mês, por cidade, nem
-- MAGIC por arquivo: o grão é o dia.
-- MAGIC
-- MAGIC **Chave do MERGE:** `(cidade, data)`. É estável: a API devolve um registro
-- MAGIC por dia, e a data de um dia nunca muda.
-- MAGIC
-- MAGIC **Versão do MERGE:** `ingestao_em`, a hora em que a linha chegou na Bronze.
-- MAGIC A API não tem campo de última atualização, então a versão é a ingestão:
-- MAGIC se o mesmo dia for extraído de novo, ele chega com `ingestao_em` maior e o
-- MAGIC MERGE atualiza a linha; se for a mesma ingestão, nada muda — e é por isso
-- MAGIC que o segundo MERGE mexe em 0 linhas (idempotência).
-- MAGIC
-- MAGIC **Escopo:** só entram os dias de 2025 das três cidades, com as variáveis
-- MAGIC diárias da API. Não entram dados de outras fontes nem de outros anos.

-- COMMAND ----------

-- 1. Garantir a estrutura
CREATE CATALOG IF NOT EXISTS clima;
CREATE SCHEMA IF NOT EXISTS clima.silver;

-- COMMAND ----------

-- 2. Contrato da Silver: schema explícito, com COMMENT em cada coluna.
-- Nenhum tipo é palpite do Auto Loader: cada coluna tem o tipo decidido aqui.
CREATE TABLE IF NOT EXISTS clima.silver.clima_diario (
  cidade STRING COMMENT 'Cidade da medição: sao_paulo, rio_de_janeiro ou belo_horizonte. Parte da chave.',
  data DATE COMMENT 'Dia da medição (America/Sao_Paulo). Parte da chave. Um registro por dia.',
  temperatura_max_c DOUBLE COMMENT 'Temperatura máxima do dia, em graus Celsius.',
  temperatura_min_c DOUBLE COMMENT 'Temperatura mínima do dia, em graus Celsius.',
  temperatura_media_c DOUBLE COMMENT 'Temperatura média do dia, em graus Celsius.',
  precipitacao_mm DOUBLE COMMENT 'Precipitação acumulada do dia, em milímetros. Zero é dia seco: é dado bom, não é erro.',
  vento_max_kmh DOUBLE COMMENT 'Velocidade máxima do vento do dia, em km/h.',
  latitude DOUBLE COMMENT 'Latitude (WGS84) do ponto consultado na API.',
  longitude DOUBLE COMMENT 'Longitude (WGS84) do ponto consultado na API.',
  fonte STRING COMMENT 'Fonte do dado. Sempre open-meteo (API de reanálise ERA5, sem chave).',
  arquivo_origem STRING COMMENT 'Arquivo da landing de onde a linha veio (rastreabilidade até a Bronze).',
  atualizado_em TIMESTAMP COMMENT 'Hora em que a linha chegou na Bronze. É a versão usada no MERGE.'
)
COMMENT 'Clima diário por cidade. Grão: uma linha por cidade por dia. Chave: (cidade, data). Fonte: Open-Meteo, 2025.';

-- COMMAND ----------

-- 3. Decisão de escopo, com a contagem de linhas
-- A Bronze tem um arquivo por mês: 12 linhas por cidade, 36 no total.
-- Cada arquivo traz os dias do mês. Esperado na Silver: 365 dias x 3 cidades = 1.095 linhas.
SELECT 'bronze_sao_paulo' AS tabela, COUNT(*) AS linhas FROM clima.bronze.clima_sao_paulo
UNION ALL
SELECT 'bronze_rio_de_janeiro', COUNT(*) FROM clima.bronze.clima_rio_de_janeiro
UNION ALL
SELECT 'bronze_belo_horizonte', COUNT(*) FROM clima.bronze.clima_belo_horizonte;

-- COMMAND ----------

-- 4. Origem unificada: explode os arrays de dias e junta as três fontes.
-- O dado da API vem em arrays paralelos (time, temperature_2m_max, ...):
-- arrays_zip junta cada posição num registro só, e o explode vira uma linha por dia.
-- A coluna fonte marca a origem de cada linha, como na aula 3.
CREATE OR REPLACE TEMP VIEW vw_clima_origem AS
SELECT
  cidade,
  TO_DATE(t.time) AS data,
  CAST(t.temperature_2m_max AS DOUBLE) AS temperatura_max_c,
  CAST(t.temperature_2m_min AS DOUBLE) AS temperatura_min_c,
  CAST(t.temperature_2m_mean AS DOUBLE) AS temperatura_media_c,
  CAST(t.precipitation_sum AS DOUBLE) AS precipitacao_mm,
  CAST(t.wind_speed_10m_max AS DOUBLE) AS vento_max_kmh,
  CAST(latitude AS DOUBLE) AS latitude,
  CAST(longitude AS DOUBLE) AS longitude,
  'open-meteo' AS fonte,
  arquivo_origem,
  ingestao_em
FROM (
  -- A Bronze não traz a coluna `cidade`: o Auto Loader só manteve `mes`
  -- como coluna de partição. Por isso a cidade vem como literal, um por
  -- tabela-fonte — a união das fontes só acontece aqui, na Silver.
  -- E o `daily` chegou na Bronze como STRING, não como STRUCT: por isso
  -- ele é convertido aqui com FROM_JSON, com o schema explícito.
  SELECT 'sao_paulo' AS cidade, FROM_JSON(daily, 'STRUCT<time:ARRAY<STRING>,temperature_2m_max:ARRAY<DOUBLE>,temperature_2m_min:ARRAY<DOUBLE>,temperature_2m_mean:ARRAY<DOUBLE>,precipitation_sum:ARRAY<DOUBLE>,wind_speed_10m_max:ARRAY<DOUBLE>>') AS daily, latitude, longitude, arquivo_origem, ingestao_em
  FROM clima.bronze.clima_sao_paulo
  UNION ALL
  SELECT 'rio_de_janeiro' AS cidade, FROM_JSON(daily, 'STRUCT<time:ARRAY<STRING>,temperature_2m_max:ARRAY<DOUBLE>,temperature_2m_min:ARRAY<DOUBLE>,temperature_2m_mean:ARRAY<DOUBLE>,precipitation_sum:ARRAY<DOUBLE>,wind_speed_10m_max:ARRAY<DOUBLE>>') AS daily, latitude, longitude, arquivo_origem, ingestao_em
  FROM clima.bronze.clima_rio_de_janeiro
  UNION ALL
  SELECT 'belo_horizonte' AS cidade, FROM_JSON(daily, 'STRUCT<time:ARRAY<STRING>,temperature_2m_max:ARRAY<DOUBLE>,temperature_2m_min:ARRAY<DOUBLE>,temperature_2m_mean:ARRAY<DOUBLE>,precipitation_sum:ARRAY<DOUBLE>,wind_speed_10m_max:ARRAY<DOUBLE>>') AS daily, latitude, longitude, arquivo_origem, ingestao_em
  FROM clima.bronze.clima_belo_horizonte
) bronze_unida
LATERAL VIEW EXPLODE(
  ARRAYS_ZIP(
    daily.time,
    daily.temperature_2m_max,
    daily.temperature_2m_min,
    daily.temperature_2m_mean,
    daily.precipitation_sum,
    daily.wind_speed_10m_max
  )
) t AS t;

-- Conferência da origem: tem que dar 1.095 dias (365 x 3 cidades).
SELECT COUNT(*) AS dias_na_origem, COUNT(DISTINCT cidade) AS cidades FROM vw_clima_origem;
SELECT cidade, COUNT(*) AS dias FROM vw_clima_origem GROUP BY cidade ORDER BY cidade;

-- COMMAND ----------

-- 5. Data quality: quatro regras escritas a partir do dado, não do palpite.
-- Antes de escrever as regras, olhei o dado de 2025 inteiro nas três cidades:
-- máxima entre 12,5 e 39,4 °C; mínima entre 5,4 e 27,9 °C; chuva entre 0 e
-- 51,8 mm; zero dias com nulo. Os intervalos das regras têm folga de propósito:
-- -10 a 45 °C e 0 a 200 mm só pegam valor quebrado, não dia quente ou chuvoso.
-- Cada regra mostra quantas linhas a violam.
SELECT 'R1_chave_sem_nulo' AS regra,
  COUNT(*) AS linhas_violando
  FROM vw_clima_origem WHERE cidade IS NULL OR data IS NULL
UNION ALL
SELECT 'R1_chave_repetida',
  (SELECT COUNT(*) FROM vw_clima_origem)
  - (SELECT COUNT(*) FROM (SELECT DISTINCT cidade, data FROM vw_clima_origem))
UNION ALL
SELECT 'R2_temperatura_fora_do_intervalo',
  COUNT(*)
  FROM vw_clima_origem
  WHERE temperatura_max_c < -10 OR temperatura_max_c > 45
     OR temperatura_min_c < -10 OR temperatura_min_c > 45
     OR temperatura_max_c < temperatura_min_c
     OR temperatura_media_c < temperatura_min_c
     OR temperatura_media_c > temperatura_max_c
UNION ALL
SELECT 'R3_precipitacao_negativa_ou_absurda',
  COUNT(*)
  FROM vw_clima_origem
  WHERE precipitacao_mm < 0 OR precipitacao_mm > 200
UNION ALL
SELECT 'R4_data_fora_de_2025_ou_no_futuro',
  COUNT(*)
  FROM vw_clima_origem
  WHERE data < DATE('2025-01-01') OR data > DATE('2025-12-31') OR data > CURRENT_DATE();

-- Conferência: até 10 linhas que violam cada regra; não altera o MERGE.
-- COMMAND ----------
-- R1: chaves nulas ou repetidas
SELECT cidade, data, temperatura_max_c, temperatura_min_c, temperatura_media_c,
  precipitacao_mm, vento_max_kmh, latitude, longitude, fonte, arquivo_origem,
  ingestao_em, ocorrencias_chave
FROM (
  SELECT *, COUNT(*) OVER (PARTITION BY cidade, data) AS ocorrencias_chave
  FROM vw_clima_origem
) AS linhas
WHERE cidade IS NULL OR data IS NULL OR ocorrencias_chave > 1
LIMIT 10;

-- COMMAND ----------
-- R2: temperaturas fora do intervalo ou inconsistentes
SELECT *
FROM vw_clima_origem
WHERE temperatura_max_c < -10 OR temperatura_max_c > 45
   OR temperatura_min_c < -10 OR temperatura_min_c > 45
   OR temperatura_max_c < temperatura_min_c
   OR temperatura_media_c < temperatura_min_c
   OR temperatura_media_c > temperatura_max_c
LIMIT 10;

-- COMMAND ----------
-- R3: precipitação negativa ou acima do limite
SELECT *
FROM vw_clima_origem
WHERE precipitacao_mm < 0 OR precipitacao_mm > 200
LIMIT 10;

-- COMMAND ----------
-- R4: data fora de 2025 ou futura
SELECT *
FROM vw_clima_origem
WHERE data < DATE('2025-01-01') OR data > DATE('2025-12-31') OR data > CURRENT_DATE()
LIMIT 10;

-- COMMAND ----------

-- MAGIC %md
-- MAGIC ### Decisão sobre as violações (por escrito)
-- MAGIC
-- MAGIC - **R1 (chave nula ou repetida):** a linha sai da Silver. Chave repetida
-- MAGIC   quebraria o MERGE, e chave nula não tem como identificar o dia.
-- MAGIC - **R2, R3 e R4 (temperatura, chuva ou data fora do plausível):** a linha
-- MAGIC   sai da Silver. É valor quebrado da grade de reanálise, não dia quente
-- MAGIC   ou chuvoso de verdade: 0 mm de chuva é dia seco e fica; 39,4 °C de
-- MAGIC   máxima fica, porque está dentro do intervalo.
-- MAGIC - **O Job não falha por causa de violação.** As linhas excluídas ficam
-- MAGIC   contadas na conferência acima e na contagem abaixo, para quem for
-- MAGIC   investigar depois. Se um dia a violação passar de 1% das linhas, aí sim
-- MAGIC   vale parar o Job e investigar a fonte — mas isso é decisão futura,
-- MAGIC   não deste projeto.

-- COMMAND ----------

-- 6. Origem filtrada: só o que passou nas quatro regras entra no MERGE.
-- A deduplicação (ROW_NUMBER) garante uma linha por chave mesmo se a API
-- devolver o mesmo dia duas vezes.
CREATE OR REPLACE TEMP VIEW vw_clima_origem_filtrada AS
SELECT cidade, data, temperatura_max_c, temperatura_min_c, temperatura_media_c,
  precipitacao_mm, vento_max_kmh, latitude, longitude, fonte, arquivo_origem,
  ingestao_em AS atualizado_em
FROM (
  SELECT *,
    ROW_NUMBER() OVER (PARTITION BY cidade, data ORDER BY ingestao_em DESC) AS rn
  FROM vw_clima_origem
  WHERE cidade IS NOT NULL AND data IS NOT NULL
    AND temperatura_max_c BETWEEN -10 AND 45
    AND temperatura_min_c BETWEEN -10 AND 45
    AND temperatura_max_c >= temperatura_min_c
    AND temperatura_media_c BETWEEN temperatura_min_c AND temperatura_max_c
    AND precipitacao_mm BETWEEN 0 AND 200
    AND data BETWEEN DATE('2025-01-01') AND DATE('2025-12-31')
    AND data <= CURRENT_DATE()
)
WHERE rn = 1;

-- Quantas linhas foram excluídas pelas regras (tem que ser 0 com o dado de 2025).
SELECT
  (SELECT COUNT(*) FROM vw_clima_origem) AS dias_na_origem,
  (SELECT COUNT(*) FROM vw_clima_origem_filtrada) AS dias_aprovados,
  (SELECT COUNT(*) FROM vw_clima_origem) - (SELECT COUNT(*) FROM vw_clima_origem_filtrada) AS dias_excluidos;

-- COMMAND ----------

-- 7. MERGE por chave, com condição de versão (primeira execução: insere tudo).
-- WHEN MATCHED só atualiza se a ingestão da origem for mais nova que a da Silver.
MERGE INTO clima.silver.clima_diario AS alvo
USING vw_clima_origem_filtrada AS origem
ON alvo.cidade = origem.cidade AND alvo.data = origem.data
WHEN MATCHED AND origem.atualizado_em > alvo.atualizado_em THEN UPDATE SET *
WHEN NOT MATCHED THEN INSERT *;

-- COMMAND ----------

-- 8. Segundo MERGE, igual ao primeiro: tem que mexer em 0 linhas.
-- É a prova de idempotência: rodar o notebook duas vezes não duplica nada,
-- porque a versão da origem já é igual à da Silver.
MERGE INTO clima.silver.clima_diario AS alvo
USING vw_clima_origem_filtrada AS origem
ON alvo.cidade = origem.cidade AND alvo.data = origem.data
WHEN MATCHED AND origem.atualizado_em > alvo.atualizado_em THEN UPDATE SET *
WHEN NOT MATCHED THEN INSERT *;

-- COMMAND ----------

-- 9. Conferência final: Silver contra Bronze.
-- Esperado: 1.095 linhas na Silver (365 dias x 3 cidades), igual à origem filtrada.
SELECT COUNT(*) AS linhas_silver FROM clima.silver.clima_diario;
SELECT cidade, COUNT(*) AS dias, MIN(data) AS primeiro_dia, MAX(data) AS ultimo_dia
FROM clima.silver.clima_diario GROUP BY cidade ORDER BY cidade;
SELECT
  (SELECT COUNT(*) FROM vw_clima_origem_filtrada) AS dias_na_origem_filtrada,
  (SELECT COUNT(*) FROM clima.silver.clima_diario) AS dias_na_silver;
