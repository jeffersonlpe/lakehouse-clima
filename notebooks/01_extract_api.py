# Databricks notebook source
# MAGIC %md
# MAGIC # 01 — Extração da API Open-Meteo para a landing
# MAGIC
# MAGIC **O que este notebook faz:** chama a API de clima histórico da Open-Meteo
# MAGIC (sem chave, sem cadastro) e grava a resposta crua, mês a mês, no volume
# MAGIC `landing` do catálogo `clima`. Nada aqui é limpo, renomeado ou tipado:
# MAGIC a Bronze é que vai ler esses arquivos depois. Este notebook só extrai.
# MAGIC
# MAGIC **API:** `https://archive-api.open-meteo.com/v1/archive`
# MAGIC (reánalise ERA5; um pedido por mês, por cidade).
# MAGIC
# MAGIC **Parâmetros (widgets):**
# MAGIC - `cidade`: a fatia da API. Uma cidade por execução do Job.
# MAGIC - `ano`: o ano a extrair (padrão: 2025).
# MAGIC
# MAGIC **Conferência:** para cada mês, a API devolve um dia por registro. O notebook
# MAGIC compara a quantidade de dias devolvida com a quantidade de dias do mês
# MAGIC e só grava o arquivo se bater. No fim, imprime o total esperado (365 dias
# MAGIC em 2025) contra o total gravado.

# COMMAND ----------

# 1. Garantir a estrutura (boa prática do curso: todo notebook garante
# o que vai usar antes de usar)
spark.sql("CREATE CATALOG IF NOT EXISTS clima")
spark.sql("CREATE SCHEMA IF NOT EXISTS clima.bronze")
spark.sql("CREATE VOLUME IF NOT EXISTS clima.bronze.landing")

# COMMAND ----------

# 2. Parâmetros
dbutils.widgets.dropdown("cidade", "sao_paulo", ["sao_paulo", "rio_de_janeiro", "belo_horizonte"])
dbutils.widgets.text("ano", "2025")

cidade = dbutils.widgets.get("cidade")
ano = int(dbutils.widgets.get("ano"))

# Coordenadas (WGS84) de cada cidade — a API só aceita latitude/longitude,
# por isso o mapa cidade -> coordenada fica aqui, e não no Job.
COORDENADAS = {
    "sao_paulo": (-23.5505, -46.6333),
    "rio_de_janeiro": (-22.9068, -43.1729),
    "belo_horizonte": (-19.9167, -43.9345),
}

latitude, longitude = COORDENADAS[cidade]
print(f"Cidade: {cidade} | lat={latitude} lon={longitude} | ano={ano}")

# COMMAND ----------

# 3. Chamada à API, mês a mês, com conferência contra a API
import calendar
import json
import time

import requests

URL_BASE = "https://archive-api.open-meteo.com/v1/archive"
VARIAVEIS_DIARIAS = "temperature_2m_max,temperature_2m_min,temperature_2m_mean,precipitation_sum,wind_speed_10m_max"

def buscar_mes(lat, lon, ano, mes):
    """Chama a API para um mês. Tenta de novo em 429 (limite) e 500 (erro do servidor)."""
    primeiro_dia = f"{ano}-{mes:02d}-01"
    ultimo_dia_numero = calendar.monthrange(ano, mes)[1]
    ultimo_dia = f"{ano}-{mes:02d}-{ultimo_dia_numero}"
    parametros = {
        "latitude": lat,
        "longitude": lon,
        "start_date": primeiro_dia,
        "end_date": ultimo_dia,
        "daily": VARIAVEIS_DIARIAS,
        "timezone": "America/Sao_Paulo",
    }
    for tentativa in range(1, 4):
        resposta = requests.get(URL_BASE, params=parametros, timeout=60)
        if resposta.status_code == 200:
            return resposta.json(), ultimo_dia_numero
        if resposta.status_code in (429, 500):
            print(f"  tentativa {tentativa}: HTTP {resposta.status_code}, esperando 10s e tentando de novo...")
            time.sleep(10)
            continue
        # 400 é erro nosso (pedido errado): não adianta tentar de novo.
        raise RuntimeError(f"API devolveu HTTP {resposta.status_code}: {resposta.text[:300]}")
    raise RuntimeError("API não respondeu após 3 tentativas.")

total_esperado = 366 if calendar.isleap(ano) else 365
total_gravado = 0

for mes in range(1, 13):
    dados, dias_no_mes = buscar_mes(latitude, longitude, ano, mes)
    dias_recebidos = len(dados["daily"]["time"])

    # Conferência da landing contra a API: a API informa um dia por registro,
    # então o que veio tem que ser exatamente a quantidade de dias do mês.
    assert dias_recebidos == dias_no_mes, (
        f"{ano}-{mes:02d}: API devolveu {dias_recebidos} dias, esperado {dias_no_mes}."
    )

    caminho = (
        f"/Volumes/clima/bronze/landing/clima/"
        f"cidade={cidade}/ano={ano}/mes={mes:02d}/dados.json"
    )
    dbutils.fs.put(caminho, json.dumps(dados), overwrite=True)
    total_gravado += dias_recebidos
    print(f"  {ano}-{mes:02d}: {dias_recebidos} dias conferidos e gravados em {caminho}")

# COMMAND ----------

# 4. Conferência final da extração
print(f"Total esperado no ano {ano}: {total_esperado} dias")
print(f"Total gravado na landing: {total_gravado} dias")
assert total_gravado == total_esperado, "Total gravado não bate com o total esperado do ano."
print("Extração conferida: landing bate com a API.")
