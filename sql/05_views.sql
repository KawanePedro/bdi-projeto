-- =====================================================================
-- 05_views.sql — Views, function taxa_ocupacao e materialized view
--
-- Rodar depois de 01_schema, 02_triggers, 03_functions e 04_seed:
--   psql -U postgres -h localhost -d reservas -f sql/05_views.sql
--
-- DECISÕES DE PROJETO (valem para tudo neste arquivo)
--   * Fuso: America/Fortaleza (o mesmo do app.py). O fuso vai escrito nas
--     próprias views, para o resultado não depender de quem consulta.
--   * Horário de funcionamento: 08h às 22h = 14 horas por dia, todos os
--     dias do mês.
--   * Taxa de ocupação = horas reservadas (ATIVAS e CONCLUIDAS) no mês
--                        / (dias do mês * 14 horas) * 100
--   * Uma reserva conta no mês em que COMEÇA (mesmo que termine no mês
--     seguinte).
--   * v_agenda_dia mostra só reservas ATIVAS e CONCLUIDAS (canceladas liberam o horário).
--     A coluna status foi mantida porque o app.py a consulta.
--
-- CONTRATO COM O app.py (nomes de colunas que o app espera)
--   v_agenda_dia:       sala_id, dia, reserva_id, inicio, fim,
--                       responsavel, qtd_pessoas, status
--   mv_ocupacao_mensal: mes (DATE), sala, tipo, total_reservas,
--                       horas_reservadas, taxa_ocupacao_pct
-- =====================================================================


-- ---------------------------------------------------------------------
-- 1) v_agenda_dia
--    Agenda de uma sala em um dia. Uso (o ORDER BY fica na consulta):
--    SELECT * FROM v_agenda_dia
--    WHERE sala_id = 1 AND dia = '2026-12-12' ORDER BY inicio;
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_agenda_dia AS
SELECT
  r.id                                                        AS reserva_id,
  s.id                                                        AS sala_id,
  s.nome                                                      AS sala,
  (lower(r.periodo) AT TIME ZONE 'America/Fortaleza')::date   AS dia,
  (lower(r.periodo) AT TIME ZONE 'America/Fortaleza')::time   AS inicio,
  (upper(r.periodo) AT TIME ZONE 'America/Fortaleza')::time   AS fim,
  u.nome                                                      AS responsavel,
  r.qtd_pessoas,
  r.status
FROM reserva r
JOIN sala    s ON s.id = r.sala_id
JOIN usuario u ON u.id = r.usuario_id
WHERE r.status in ('ATIVA', 'CONCLUIDA');


-- ---------------------------------------------------------------------
-- 2) v_reservas_usuario
--    Todas as reservas de cada usuário (ativas, canceladas e concluídas).
--    Uso: SELECT * FROM v_reservas_usuario
--         WHERE usuario_id = 1 ORDER BY dia DESC, inicio;
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_reservas_usuario AS
SELECT
  r.usuario_id,
  r.id                                                        AS reserva_id,
  s.nome                                                      AS sala,
  s.tipo::text                                                AS tipo_sala,
  (lower(r.periodo) AT TIME ZONE 'America/Fortaleza')::date   AS dia,
  (lower(r.periodo) AT TIME ZONE 'America/Fortaleza')::time   AS inicio,
  (upper(r.periodo) AT TIME ZONE 'America/Fortaleza')::time   AS fim,
  r.qtd_pessoas,
  r.status,
  r.criada_em
FROM reserva r
JOIN sala s ON s.id = r.sala_id;


-- ---------------------------------------------------------------------
-- 3) taxa_ocupacao(sala, mes)
--    Retorna o percentual de ocupação de uma sala em um mês.
--    p_mes pode ser qualquer data do mês desejado.
--    Uso: SELECT taxa_ocupacao(1, '2026-12-01');
--    Sala sem reservas no mês retorna 0.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION taxa_ocupacao(p_sala_id INT, p_mes DATE)
RETURNS NUMERIC
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
STABLE
AS $$
  WITH mes AS (
    SELECT date_trunc('month', p_mes::timestamp)                       AS inicio,
           date_trunc('month', p_mes::timestamp) + INTERVAL '1 month'  AS fim
  )
  SELECT round(
           COALESCE(SUM(EXTRACT(EPOCH FROM (upper(r.periodo) - lower(r.periodo))) / 3600), 0)
           / (EXTRACT(DAY FROM (m.fim - m.inicio)) * 14)   -- 14 h/dia (08h-22h)
           * 100
         , 2)
  FROM mes m
  LEFT JOIN reserva r
         ON r.sala_id = p_sala_id
        AND r.status in ('ATIVA', 'CONCLUIDA')
        AND (lower(r.periodo) AT TIME ZONE 'America/Fortaleza') >= m.inicio
        AND (lower(r.periodo) AT TIME ZONE 'America/Fortaleza') <  m.fim
  GROUP BY m.inicio, m.fim;
$$;


-- ---------------------------------------------------------------------
-- 4) mv_ocupacao_mensal
--    Resumo por sala e mês. É uma "foto" dos dados: só se atualiza com
--      REFRESH MATERIALIZED VIEW CONCURRENTLY mv_ocupacao_mensal;
--    (atualizar sempre depois do seed e depois de cargas grandes).
--    Salas sem nenhuma reserva ativa ou concluída no mês não aparecem na view.
--    Uso: SELECT * FROM mv_ocupacao_mensal
--         WHERE mes = '2026-12-01' ORDER BY taxa_ocupacao_pct DESC;
-- ---------------------------------------------------------------------
DROP MATERIALIZED VIEW IF EXISTS mv_ocupacao_mensal;

CREATE MATERIALIZED VIEW mv_ocupacao_mensal AS
WITH base AS (
  SELECT
    r.sala_id,
    date_trunc('month', lower(r.periodo) AT TIME ZONE 'America/Fortaleza')::date AS mes,
    EXTRACT(EPOCH FROM (upper(r.periodo) - lower(r.periodo))) / 3600             AS horas
  FROM reserva r
  WHERE r.status in ('ATIVA', 'CONCLUIDA')
)
SELECT
  s.id                             AS sala_id,
  s.nome                           AS sala,
  s.tipo::text                     AS tipo,
  b.mes,
  count(*)                         AS total_reservas,
  round(sum(b.horas), 2)           AS horas_reservadas,
  taxa_ocupacao(s.id, b.mes)       AS taxa_ocupacao_pct
FROM base b
JOIN sala s ON s.id = b.sala_id
GROUP BY s.id, s.nome, s.tipo, b.mes;

-- Índice único: obrigatório para o REFRESH ... CONCURRENTLY
CREATE UNIQUE INDEX ux_mv_ocupacao_mensal
  ON mv_ocupacao_mensal (sala_id, mes);
