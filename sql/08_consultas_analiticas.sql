-- 08_consultas_analiticas.sql — 5 consultas analíticas
--  psql -U postgres -h localhost -d reservas -f sql/07_consultas_analiticas.sql
-- "Reserva efetiva" = status ATIVA ou CONCLUIDA


-- CONSULTA 1 
-- Pergunta: quantas reservas efetivas cada tipo de usuário fez em cada
-- tipo de sala, e quão cheias as salas ficaram em média? Mostrar só as
-- combinações com mais de 300 reservas.

SELECT
  u.tipo                                                      AS tipo_usuario,
  s.tipo                                                      AS tipo_sala,
  count(*)                                                    AS reservas,
  round(avg(r.qtd_pessoas), 1)                                AS media_pessoas,
  round(avg(r.qtd_pessoas::numeric / s.capacidade) * 100, 1)  AS lotacao_media_pct
FROM reserva r
JOIN usuario u ON u.id = r.usuario_id
JOIN sala    s ON s.id = r.sala_id
WHERE r.status IN ('ATIVA', 'CONCLUIDA')
GROUP BY u.tipo, s.tipo
HAVING count(*) > 300
ORDER BY reservas DESC;

-- CONSULTA 2
-- Pergunta: quais usuários têm taxa de cancelamento maior que a taxa
-- média do sistema todo?

SELECT
  u.id,
  u.nome,
  u.tipo,
  count(*)                                          AS total_reservas,
  count(*) FILTER (WHERE r.status = 'CANCELADA')    AS canceladas,
  round(100.0 * count(*) FILTER (WHERE r.status = 'CANCELADA') / count(*), 1) AS taxa_cancelamento_pct
FROM usuario u
JOIN reserva r ON r.usuario_id = u.id
GROUP BY u.id, u.nome, u.tipo
HAVING 100.0 * count(*) FILTER (WHERE r.status = 'CANCELADA') / count(*) >
       (SELECT 100.0 * count(*) FILTER (WHERE status = 'CANCELADA') / count(*)
        FROM reserva)
   AND count(*) >= 20          
ORDER BY taxa_cancelamento_pct DESC
LIMIT 10;


-- CONSULTA 3
-- Pergunta: quantas horas foram reservadas por mês em salas e em
-- laboratórios, e quanto isso mudou em relação ao mês anterior?

WITH horas_por_mes AS (
  SELECT
    s.tipo,
    date_trunc('month', lower(r.periodo) AT TIME ZONE 'America/Fortaleza')::date AS mes,
    sum(EXTRACT(EPOCH FROM upper(r.periodo) - lower(r.periodo)) / 3600)         AS horas
  FROM reserva r
  JOIN sala s ON s.id = r.sala_id
  WHERE r.status IN ('ATIVA', 'CONCLUIDA')
  GROUP BY s.tipo, mes
)
SELECT
  tipo,
  to_char(mes, 'YYYY-MM')                                          AS mes,
  round(horas)                                                     AS horas,
  round(horas - LAG(horas) OVER (PARTITION BY tipo ORDER BY mes))  AS variacao_mes_anterior
FROM horas_por_mes
ORDER BY tipo, mes;


-- CONSULTA 4
-- Pergunta: em cada mês, quais foram as 3 salas com mais horas
-- reservadas?

WITH horas_sala_mes AS (
  SELECT
    s.nome                                                                       AS sala,
    date_trunc('month', lower(r.periodo) AT TIME ZONE 'America/Fortaleza')::date AS mes,
    sum(EXTRACT(EPOCH FROM upper(r.periodo) - lower(r.periodo)) / 3600)         AS horas
  FROM reserva r
  JOIN sala s ON s.id = r.sala_id
  WHERE r.status IN ('ATIVA', 'CONCLUIDA')
  GROUP BY s.nome, mes
),
ranking AS (
  SELECT
    sala,
    mes,
    horas,
    RANK() OVER (PARTITION BY mes ORDER BY horas DESC) AS posicao
  FROM horas_sala_mes
)
SELECT to_char(mes, 'YYYY-MM') AS mes, posicao, sala, round(horas) AS horas
FROM ranking
WHERE posicao <= 3
ORDER BY mes, posicao;


-- CONSULTA 5
-- Pergunta: em que dias da semana acontecem as reservas, que percentual
-- do total cada dia representa e qual o percentual acumulado?

SELECT
  (ARRAY['Segunda','Terça','Quarta','Quinta','Sexta','Sábado','Domingo'])[dia_num] AS dia_semana,
  reservas,
  round(100.0 * reservas / sum(reservas) OVER (), 1)                              AS pct_do_total,
  round(100.0 * sum(reservas) OVER (ORDER BY dia_num) / sum(reservas) OVER (), 1) AS pct_acumulado
FROM (
  SELECT
    EXTRACT(ISODOW FROM lower(periodo) AT TIME ZONE 'America/Fortaleza')::int AS dia_num,  -- 1 = segunda ... 7 = domingo
    count(*) AS reservas
  FROM reserva
  WHERE status IN ('ATIVA', 'CONCLUIDA')
  GROUP BY dia_num
) AS por_dia
ORDER BY dia_num;
