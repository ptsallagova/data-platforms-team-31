# ДЗ5, часть 4. Запись в Hive и интеграция с Prefect

Один запуск Prefect выполняет весь процесс. Flow участницы 1 отправляет PySpark-приложение в YARN в режиме cluster и проверяет, что оно завершилось как `FINISHED / SUCCEEDED`. Приложение вызывает `load_data(spark)` и `transform_data(...)` из частей 2 и 3 и записывает новый Parquet в HDFS. После успешного завершения YARN Prefect проверяет Parquet через HiveServer2 и публикует таблицу `hw5.covid_monthly`.

Ожидаемый результат на датасете команды — **5 544 строки**, по одной на пару `country` и `month`. `report_date` показывает дату накопительных показателей. Схема Hive берётся из DataFrame части 3. Автоматическая проверка сверяет число строк, отсутствие дубликатов и заполненность ключа и `report_date`.

## 1. Подготовить файлы

В архиве эта инструкция и пять файлов внутри `hw5-prefect/`:

- `covid_monthly.py` — общее Spark-приложение.
- `hw5_flow.py` — итоговый Prefect flow и публикация в Hive.
- `run-part4.sh` — запуск с сохранением лога и кода завершения.
- `flow.py` и `spark_runner.py` — файлы участницы 1 с добавленным параметром `py_files`. Основной flow передаёт через него оба модуля на узлы YARN; запуск smoke-теста остаётся доступен прежней командой.

Обновления к `flow.py` и `spark_runner.py` подготовлены по коммиту команды `a5c2903` от 19 ноября. Окружение и Prefect API используются из части 1. [Инструкция участницы 1](https://github.com/ptsallagova/data-platforms-team-31/blob/a5c2903c44d11b2f320090b7f32ad8924802f68b/hw5-prefect/README.md)

Перенеси `hw5-part4.zip` на `team-31-nn` в `/tmp/hw5-part4.zip`. Если переносишь через edge, подставь действующий SSH-ключ и путь к архиву.

```bash
# На Mac, в каталоге с архивом. Подставь имя своего ключа.
scp -i ~/.ssh/ИМЯ_КЛЮЧА hw5-part4.zip team@2.59.82.188:/tmp/hw5-part4.zip

# На edge, в сессии team@team-31-en
scp -i ~/.ssh/team_internal /tmp/hw5-part4.zip team@team-31-nn:/tmp/hw5-part4.zip
ssh -i ~/.ssh/team_internal team@team-31-nn
```

На `team-31-nn`, под пользователем `team`, установи файлы части 4 в отдельный каталог:

```bash
hw5_tmp="$(mktemp -d)"
unzip -q /tmp/hw5-part4.zip -d "$hw5_tmp"
sudo install -d -o hadoop -g hadoop -m 755 /home/hadoop/hw5_part4
sudo install -o hadoop -g hadoop -m 644 \
  "$hw5_tmp"/hw5-prefect/{covid_monthly.py,hw5_flow.py,run-part4.sh,flow.py,spark_runner.py} \
  /home/hadoop/hw5_part4/
sudo -iu hadoop
```

## 2. Проверить окружение на NameNode

Дальше команды выполняются в сессии `hadoop@team-31-nn`. Удобно открыть `tmux new -s hw5` и запускать команды внутри него.

```bash
cd /home/hadoop/hw5_part4

ls -l /opt/prefect_project/load_data.py /home/hadoop/hw5_part3/transformations.py
test -r /opt/prefect_project/load_data.py &&
  test -r /home/hadoop/hw5_part3/transformations.py

export PREFECT_API_URL=http://127.0.0.1:4200/api
/home/hadoop/hw4_part1/.venv/bin/prefect server status --wait --timeout 60

systemctl is-active hive-metastore hive-server2
```

Если сервер Prefect остановлен, запусти его из окружения части 1 и повтори проверку:

```bash
/home/hadoop/hw4_part1/.venv/bin/prefect server start \
  --host 127.0.0.1 --port 4200 --background
```

Для другого расположения виртуального окружения передай `HW5_PYTHON=/путь/к/.venv/bin/python` перед `bash run-part4.sh`. Если Hive-сервисы неактивны или файлы частей 2–3 недоступны пользователю `hadoop`, сначала восстановите доступ вместе с участницей, которая настраивала этот шаг.

## 3. Запустить два раза через Prefect

```bash
cd /home/hadoop/hw5_part4
bash run-part4.sh --expected-rows 5544
```

После первого успешного запуска повтори ту же команду. Запускай последовательно. В обоих запусках ожидаются:

- `HW4_SUCCESS … state=FINISHED final_state=SUCCEEDED` — сообщение из существующего flow участницы 1.
- `Hive OK: hw5.covid_monthly | rows=5544 | duplicate_keys=0`.
- Итоговый flow `hw5-covid-hdfs-to-hive` в состоянии `Completed`.

У второго запуска будет новый application ID и новый каталог `run_…/data` в HDFS. При публикации меняется `LOCATION` одной внешней таблицы. Поэтому число строк остаётся прежним, а предыдущие снимки сохраняются в HDFS. Если проверка нового снимка завершается ошибкой, flow завершается с ошибкой до переключения таблицы. Ручное партиционирование для ДЗ5 не требуется.

Сохрани ссылки на два запуска Prefect или файлы `logs/hw5-*.log`. Отчёт YARN и клиентский лог Spark находятся в `logs/<id_запуска_подчинённого_flow>/`. Если Spark завершился ошибкой, в первую очередь проверь `spark-submit.log`, а для лога драйвера используй `/home/hadoop/hadoop/bin/yarn logs -applicationId <application_id>`.

## 4. Проверить итоговую таблицу через Beeline

На `team-31-nn` под пользователем `hadoop`:

```bash
JAVA_HOME=/home/hadoop/java HADOOP_HOME=/home/hadoop/hadoop \
HIVE_CONF_DIR=/home/hadoop/hive-server2-conf \
/home/hadoop/hive/bin/beeline -u jdbc:hive2://team-31-nn:10000/default -n hadoop
```

Внутри Beeline:

```sql
DESCRIBE FORMATTED hw5.covid_monthly;

SELECT country, `month`, report_date
FROM hw5.covid_monthly
LIMIT 5;

SET hive.compute.query.using.stats=false;

SELECT COUNT(*) AS rows_total
FROM hw5.covid_monthly;

SELECT country, `month`, COUNT(*) AS copies
FROM hw5.covid_monthly
GROUP BY country, `month`
HAVING COUNT(*) > 1;
```

Ожидается тип `EXTERNAL_TABLE`, `Location` из последнего запуска, 5 строк-примеров, `rows_total = 5544` и пустой список дубликатов. Чтобы выйти, введи `!quit`.

## 5. Добавить решение в командный репозиторий

Вернись из сессии `hadoop` к пользователю `team` командой `exit`. В клоне репозитория обнови ветку и проверь, менялись ли файлы участницы 1 после коммита, по которому подготовлена интеграция.

```bash
cd ~/data-platforms-team-31
git status --short
git pull --ff-only
git diff a5c2903 -- hw5-prefect/flow.py hw5-prefect/spark_runner.py
```

Если рабочее дерево чистое и последнее сравнение пустое, распакуй файлы в корень клона и проверь дифф:

```bash
unzip -o /tmp/hw5-part4.zip
git diff -- hw5-prefect/flow.py hw5-prefect/spark_runner.py
git add hw5-prefect/{README-part4.md,covid_monthly.py,hw5_flow.py,run-part4.sh,flow.py,spark_runner.py}
git diff --cached --check
git status --short
git commit -m "hw5: publish Prefect Spark results to Hive"
git push
```

Если два файла участницы 1 уже изменены, перенеси добавление `py_files` в текущую версию вручную и повтори проверку на кластере перед коммитом. В сдаче приложи ссылку на каталог `hw5-prefect` с этой инструкцией и два фактических результата прогона.
