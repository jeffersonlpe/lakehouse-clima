-- Databricks notebook source
-- MAGIC %md
-- MAGIC # 04 — Gold em SQL simples
-- MAGIC
-- MAGIC **O que este notebook faz:** cria as duas tabelas Gold a partir da Silver,
-- MAGIC em SQL simples, como na aula 3. A Gold é a camada que o negócio consome:
-- MAGIC quem for ler este notebook não precisa saber Python nem entender a API,
-- MAGIC só SQL.
-- MAGIC
-- MAGIC **Tabela 1 — `clima_mensal_por_cidade`:** como variam temperatura e chuva
-- MAGIC de cada cidade, mês a mês? (Responde à pergunta do projeto no nível mensal.)
-- MAGIC
-- MAGIC **Tabela 2 — `dias_extremos_por_cidade`:** quais foram os dias de calor
-- MAGIC (máxima a partir de 30 °C) e de chuva forte (a partir de 20 mm) em cada
-- MAGIC cidade? (Responde à pergunta do projeto no nível do dia.)
-- MAGIC
-- MAGIC Cada tabela tem sua conferência contra a Silver logo abaixo da criação.

-- COMMAND ----------

-- 1. Garantir a estrutura
CREATE CATALOG IF NOT EXISTS clima;
CREATE SCHEMA IF NOT EXISTS clima.gold;

-- COMMAND ----------

-- 2. Gold 1: clima mensal por cidade (grão: uma linha por cidade por mês)
CREATE OR REPLACE TABLE clima.gold.clima_mensal_por_cidade
COMMENT 'Temperatura e chuva por cidade por mês, em 2025. Grão: uma linha por cidade por mês. Fonte: clima.silver.clima_diario.'
AS
SELECT
  cidade,
  YEAR(data) AS ano,
  MONTH(data) AS mes,
  COUNT(*) AS dias_no_mes,
  ROUND(AVG(temperatura_media_c), 1) AS temperatura_media_c,
  MAX(temperatura_max_c) AS temperatura_max_c,
  MIN(temperatura_min_c) AS temperatura_min_c,
  ROUND(SUM(precipitacao_mm), 1) AS precipitacao_total_mm,
  SUM(CASE WHEN precipitacao_mm >= 1 THEN 1 ELSE 0 END) AS dias_com_chuva,
  ROUND(100.0 * SUM(CASE WHEN precipitacao_mm >= 1 THEN 1 ELSE 0 END) / COUNT(*), 1) AS pct_dias_com_chuva
FROM clima.silver.clima_diario
GROUP BY cidade, YEAR(data), MONTH(data);

-- Conferência da Gold 1 contra a Silver:
-- a soma da chuva mensal tem que ser igual à soma da chuva diária,
-- e a soma dos dias tem que ser igual à quantidade de linhas da Silver (1.095).
SELECT
  (SELECT ROUND(SUM(precipitacao_total_mm), 1) FROM clima.gold.clima_mensal_por_cidade) AS chuva_total_gold_mm,
  (SELECT ROUND(SUM(precipitacao_mm), 1) FROM clima.silver.clima_diario) AS chuva_total_silver_mm,
  (SELECT SUM(dias_no_mes) FROM clima.gold.clima_mensal_por_cidade) AS dias_gold,
  (SELECT COUNT(*) FROM clima.silver.clima_diario) AS dias_silver;

-- COMMAND ----------

-- 3. Gold 2: dias extremos por cidade (grão: uma linha por cidade por dia extremo)
-- Calor: máxima a partir de 30 °C. Chuva forte: a partir de 20 mm no dia.
-- Os limites foram escolhidos olhando o dado: a máxima de 2025 chegou a 39,4 °C
-- e o dia mais chuvoso teve 51,8 mm, então 30 °C e 20 mm separam os dias
-- realmente fora do comum sem esvaziar a tabela.
CREATE OR REPLACE TABLE clima.gold.dias_extremos_por_cidade
COMMENT 'Dias de calor (máxima a partir de 30 °C) e de chuva forte (a partir de 20 mm) por cidade, em 2025. Grão: uma linha por cidade por dia extremo. Fonte: clima.silver.clima_diario.'
AS
SELECT
  cidade,
  data,
  temperatura_max_c,
  precipitacao_mm,
  CASE
    WHEN temperatura_max_c >= 30 AND precipitacao_mm >= 20 THEN 'calor_e_chuva_forte'
    WHEN temperatura_max_c >= 30 THEN 'calor'
    ELSE 'chuva_forte'
  END AS tipo_extremo
FROM clima.silver.clima_diario
WHERE temperatura_max_c >= 30 OR precipitacao_mm >= 20;

-- Conferência da Gold 2 contra a Silver:
-- nenhum dia extremo pode existir fora da Silver, e a maior temperatura da Gold
-- tem que ser igual à maior temperatura da Silver.
SELECT
  (SELECT COUNT(*) FROM clima.gold.dias_extremos_por_cidade) AS dias_extremos_gold,
  (SELECT COUNT(*) FROM clima.silver.clima_diario
    WHERE temperatura_max_c >= 30 OR precipitacao_mm >= 20) AS dias_extremos_esperados,
  (SELECT MAX(temperatura_max_c) FROM clima.gold.dias_extremos_por_cidade) AS maior_temp_gold,
  (SELECT MAX(temperatura_max_c) FROM clima.silver.clima_diario) AS maior_temp_silver;

-- COMMAND ----------
-- Conferência explícita das contagens de dias extremos entre Silver e Gold.
WITH contagens AS (
  SELECT
    (SELECT COUNT(*) FROM clima.silver.clima_diario
      WHERE temperatura_max_c >= 30 OR precipitacao_mm >= 20) AS dias_silver,
    (SELECT COUNT(*) FROM clima.gold.dias_extremos_por_cidade) AS dias_gold
)
SELECT
  dias_silver AS dias_extremos_silver,
  dias_gold AS dias_extremos_gold,
  dias_silver = dias_gold AS contagens_batem
FROM contagens;

-- COMMAND ----------
SELECT cidade, tipo_extremo, COUNT(*) AS dias
FROM clima.gold.dias_extremos_por_cidade
GROUP BY cidade, tipo_extremo ORDER BY cidade, tipo_extremo;
