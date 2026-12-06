-- =====================================================================
-- 99_explain.sql — Experimento EXPLAIN ANALYZE: antes e depois dos índices
--
-- Roda TUDO de uma vez e gera a evidência para o relatório.
-- NÃO faz parte da recriação do banco (ele apaga e recria os índices).
--
-- Rodar a partir da RAIZ do projeto (o \i abaixo usa caminho relativo),
-- com o banco já populado pelo seed:
--
--   Na tela:
--     psql -P pager=off -U postgres -h localhost -d reservas -v ON_ERROR_STOP=1 -f sql/99_explain.sql
--
--   Salvando em arquivo (sem estragar os acentos):
--     cmd /c "psql -U postgres -h localhost -d reservas -v ON_ERROR_STOP=1 -f sql/99_explain.sql > docs\resultado_explain.txt 2>&1"
--
-- Em cada consulta, a 1ª execução é de AQUECIMENTO do cache (descartar) e a
-- 2ª é a que vale: usar o "Execution Time" e os "Buffers" dela.
-- =====================================================================

\echo
\echo '=== PREPARAÇÃO: estado "antes" (sem os índices do projeto) ==='
DROP INDEX IF EXISTS idx_reserva_usuario;
DROP INDEX IF EXISTS idx_reserva_sala_dia;
ANALYZE reserva;

-- Parâmetros escolhidos a partir dos dados (para garantir que há linhas)
-- usuário com mais reservas:
SELECT usuario_id AS usuario_teste
FROM reserva
GROUP BY usuario_id
ORDER BY count(*) DESC, usuario_id
LIMIT 1 \gset

-- uma sala e um dia que existem na tabela:
SELECT sala_id AS sala_teste,
       (lower(periodo) AT TIME ZONE 'America/Fortaleza')::date AS dia_teste
FROM reserva
WHERE id = (SELECT max(id) / 2 FROM reserva) \gset

\echo 'Parâmetros: usuario_teste =' :usuario_teste ', sala_teste =' :sala_teste ', dia_teste =' :dia_teste

\echo
\echo 'Índices existentes na tabela reserva (ANTES):'
SELECT indexrelid::regclass AS indice,
       pg_size_pretty(pg_relation_size(indexrelid)) AS tamanho
FROM pg_index
WHERE indrelid = 'reserva'::regclass
ORDER BY indexrelid::regclass::text;


-- =====================================================================
-- CONSULTA 1 — reservas de um usuário (ANTES)
-- =====================================================================
\echo
\echo '##### CONSULTA 1 — ANTES — execução 1 (aquecimento, descartar) #####'
EXPLAIN (ANALYZE, BUFFERS)
SELECT reserva_id, sala, dia, inicio, fim, status
FROM v_reservas_usuario
WHERE usuario_id = :usuario_teste;

\echo
\echo '##### CONSULTA 1 — ANTES — execução 2 (VALE: usar este plano) #####'
EXPLAIN (ANALYZE, BUFFERS)
SELECT reserva_id, sala, dia, inicio, fim, status
FROM v_reservas_usuario
WHERE usuario_id = :usuario_teste;


-- =====================================================================
-- CONSULTA 2 — agenda de uma sala em um dia (ANTES)
-- =====================================================================
\echo
\echo '##### CONSULTA 2 — ANTES — execução 1 (aquecimento, descartar) #####'
EXPLAIN (ANALYZE, BUFFERS)
SELECT reserva_id, inicio, fim, responsavel, qtd_pessoas, status
FROM v_agenda_dia
WHERE sala_id = :sala_teste AND dia = :'dia_teste';

\echo
\echo '##### CONSULTA 2 — ANTES — execução 2 (VALE: usar este plano) #####'
EXPLAIN (ANALYZE, BUFFERS)
SELECT reserva_id, inicio, fim, responsavel, qtd_pessoas, status
FROM v_agenda_dia
WHERE sala_id = :sala_teste AND dia = :'dia_teste';


-- =====================================================================
-- CRIAÇÃO DOS ÍNDICES (o conteúdo vem do arquivo 07_indices.sql)
-- =====================================================================
\echo
\echo '=== CRIANDO OS ÍNDICES (07_indices.sql) ==='
\i sql/07_indices.sql

\echo
\echo 'Índices existentes na tabela reserva (DEPOIS):'
SELECT indexrelid::regclass AS indice,
       pg_size_pretty(pg_relation_size(indexrelid)) AS tamanho
FROM pg_index
WHERE indrelid = 'reserva'::regclass
ORDER BY indexrelid::regclass::text;

\echo
\echo 'Tamanho da tabela reserva:'
SELECT pg_size_pretty(pg_relation_size('reserva')) AS tabela;


-- =====================================================================
-- CONSULTA 1 — DEPOIS
-- =====================================================================
\echo
\echo '##### CONSULTA 1 — DEPOIS — execução 1 (aquecimento, descartar) #####'
EXPLAIN (ANALYZE, BUFFERS)
SELECT reserva_id, sala, dia, inicio, fim, status
FROM v_reservas_usuario
WHERE usuario_id = :usuario_teste;

\echo
\echo '##### CONSULTA 1 — DEPOIS — execução 2 (VALE: usar este plano) #####'
EXPLAIN (ANALYZE, BUFFERS)
SELECT reserva_id, sala, dia, inicio, fim, status
FROM v_reservas_usuario
WHERE usuario_id = :usuario_teste;


-- =====================================================================
-- CONSULTA 2 — DEPOIS
-- =====================================================================
\echo
\echo '##### CONSULTA 2 — DEPOIS — execução 1 (aquecimento, descartar) #####'
EXPLAIN (ANALYZE, BUFFERS)
SELECT reserva_id, inicio, fim, responsavel, qtd_pessoas, status
FROM v_agenda_dia
WHERE sala_id = :sala_teste AND dia = :'dia_teste';

\echo
\echo '##### CONSULTA 2 — DEPOIS — execução 2 (VALE: usar este plano) #####'
EXPLAIN (ANALYZE, BUFFERS)
SELECT reserva_id, inicio, fim, responsavel, qtd_pessoas, status
FROM v_agenda_dia
WHERE sala_id = :sala_teste AND dia = :'dia_teste';

\echo
\echo '=== FIM DO EXPERIMENTO ==='