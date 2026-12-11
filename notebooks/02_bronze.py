# Databricks notebook source
# MAGIC %md
# MAGIC # 02 — Bronze parametrizada (um notebook só, para todas as cidades)
# MAGIC
# MAGIC **O que este notebook faz:** lê os arquivos crus da landing com o Auto Loader
# MAGIC e cria a tabela Bronze da cidade passada no widget. É o mesmo notebook para
# MAGIC São Paulo, Rio de Janeiro e Belo Horizonte: só muda o parâmetro `cidade`.
# MAGIC É por isso que a Bronze é parametrizada (requisito 3 e aula 3).
# MAGIC
# MAGIC **O que a Bronze promete (e cumpre):**
# MAGIC - O dado chega do jeito que a API devolveu: nada é limpo, renomeado ou tipado.
# MAGIC - Só entram duas colunas de auditoria: `ingestao_em` (quando a linha chegou)
# MAGIC   e `arquivo_origem` (de qual arquivo ela veio).
# MAGIC - O Auto Loader guarda um checkpoint: se o notebook rodar de novo, ele só lê
# MAGIC   arquivo novo. Não duplica o que já foi lido.
# MAGIC
# MAGIC **Parâmetros (widgets):**
# MAGIC - `cidade`: a fatia da API. A landing lida e a tabela criada saem daqui.
# MAGIC - `ano`: o ano a carregar (padrão: 2025).
# MAGIC
# MAGIC **Tabela criada:** `clima.bronze.clima_<cidade>` — por exemplo,
# MAGIC `clima.bronze.clima_sao_paulo`. Uma tabela por fonte, como na aula 3
# MAGIC (uma Bronze por fonte; a união das fontes só acontece na Silver).

# COMMAND ----------

# 1. Garantir a estrutura
spark.sql("CREATE CATALOG IF NOT EXISTS clima")
spark.sql("CREATE SCHEMA IF NOT EXISTS clima.bronze")
spark.sql("CREATE VOLUME IF NOT EXISTS clima.bronze.landing")

# COMMAND ----------

# 2. Parâmetros — a landing e a tabela saem daqui, ninguém escolhe à mão
dbutils.widgets.dropdown("cidade", "sao_paulo", ["sao_paulo", "rio_de_janeiro", "belo_horizonte"])
dbutils.widgets.text("ano", "2025")

cidade = dbutils.widgets.get("cidade")
ano = dbutils.widgets.get("ano")
tabela_bronze = f"clima.bronze.clima_{cidade}"

caminho_landing = f"/Volumes/clima/bronze/landing/clima/cidade={cidade}/ano={ano}"
caminho_checkpoint = f"/Volumes/clima/bronze/landing/_checkpoint/clima_{cidade}"
caminho_schema = f"/Volumes/clima/bronze/landing/_checkpoint/clima_{cidade}/schema"

print(f"Cidade: {cidade}")
print(f"Landing: {caminho_landing}")
print(f"Tabela Bronze: {tabela_bronze}")

# COMMAND ----------

# 3. Leitura com Auto Loader
# O arquivo da API é um JSON com um objeto por mês (não é um JSON por linha),
# por isso a opção multiLine é obrigatória: sem ela, cada linha do arquivo
# viraria uma linha quebrada na tabela.
# As pastas cidade=/ano=/mes= viram colunas de partição automaticamente.
from pyspark.sql import functions as F

df_bronze = (
    spark.readStream
    .format("cloudFiles")
    .option("cloudFiles.format", "json")
    .option("cloudFiles.schemaLocation", caminho_schema)
    .option("multiLine", "true")
    .load(caminho_landing)
    # Colunas de auditoria: as únicas que a Bronze pode acrescentar.
    .withColumn("ingestao_em", F.current_timestamp())
    .withColumn("arquivo_origem", F.col("_metadata.file_path"))
)

# COMMAND ----------

# 4. Escrita na tabela Delta, com checkpoint (trigger once: lê o que há de novo e para)
(
    df_bronze.writeStream
    .format("delta")
    .outputMode("append")
    .option("checkpointLocation", caminho_checkpoint)
    .trigger(once=True)
    .toTable(tabela_bronze)
)

# COMMAND ----------

# 5. Conferência: quantos arquivos-mês viraram linhas na Bronze
# Esperado: 12 linhas (um arquivo por mês do ano), uma por mês.
spark.sql(f"SELECT COUNT(*) AS linhas_bronze FROM {tabela_bronze}").display()
spark.sql(
    f"SELECT mes, COUNT(*) AS linhas FROM {tabela_bronze} GROUP BY mes ORDER BY mes"
).display()
