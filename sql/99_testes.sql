-- =====================================================================
-- 99_testes.sql
-- Roteiro de testes: triggers, constraints EXCLUDE e views
-- =====================================================================
-- PRÉ-REQUISITOS (nesta ordem):
--   1) reset do schema:  DROP SCHEMA public CASCADE; CREATE SCHEMA public;
--   2) 01_schema.sql   (com sem_conflito e usuario_sem_conflito)
--   3) 02_triggers.sql
--   4) 05_views.sql    (usada no teste 13; o 05 não depende do seed)
--   Não rodar o 04_seed.sql antes: o SETUP abaixo assume banco vazio.
--
-- COMO EXECUTAR:
--   * O SETUP pode ser executado de uma vez.
--   * Os TESTES devem ser executados UM COMANDO POR VEZ, porque vários
--     deles devem dar erro de propósito (com psql -f e ON_ERROR_STOP o
--     script pararia no primeiro erro esperado).
--
-- ATENÇÃO: as datas assumem execução antes de dezembro de 2026. As
-- reservas de 12/2026 precisam ser FUTURAS para valer o limite de 3
-- ativas futuras; depois dessa data, troque o ano/mês nas datas.
--
-- REGRAS EM TESTE
--   - duração máxima da reserva: 2 horas              (02_triggers.sql)
--   - qtd_pessoas <= capacidade da sala               (02_triggers.sql)
--   - no máximo 3 reservas ATIVAS FUTURAS por usuário (02_triggers.sql)
--   - mesma sala, mesmo horário: EXCLUDE "sem_conflito"
--   - mesmo usuário, mesmo horário (salas diferentes):
--     EXCLUDE "usuario_sem_conflito"
--   - reservas CONCLUIDAS aparecem na agenda e no relatório;
--     CANCELADAS não (05_views.sql)
-- =====================================================================


-- =====================================================================
-- SETUP
-- =====================================================================
INSERT INTO usuario (nome, email, tipo) VALUES ('Usuario Um',   'um@email.com',   'ALUNO');
INSERT INTO usuario (nome, email, tipo) VALUES ('Usuario Dois', 'dois@email.com', 'ALUNO');
INSERT INTO sala (nome, tipo, capacidade) VALUES ('Sala 101', 'SALA', 40);
INSERT INTO sala (nome, tipo, capacidade) VALUES ('Sala 102', 'SALA', 40);
-- Esperado: usuario id 1 e 2; sala id 1 e 2 (capacidade 40 cada)


-- =====================================================================
-- TESTE 1: duração acima do limite (3h)
-- Esperado: ERRO [P0001]
--   "A duração máxima de uma reserva é de 2 horas."
-- =====================================================================
INSERT INTO reserva (usuario_id, sala_id, periodo, qtd_pessoas)
VALUES (1, 1, tstzrange('2026-12-10 08:00-03', '2026-12-10 11:00-03', '[)'), 10);


-- =====================================================================
-- TESTE 2: capacidade excedida (50 pessoas em sala de 40)
-- Esperado: ERRO [P0001]
--   "A sala comporta no máximo 40 pessoas (solicitado: 50)."
-- =====================================================================
INSERT INTO reserva (usuario_id, sala_id, periodo, qtd_pessoas)
VALUES (1, 1, tstzrange('2026-12-10 08:00-03', '2026-12-10 10:00-03', '[)'), 50);


-- =====================================================================
-- TESTES 3, 4 e 5: três reservas válidas, em dias diferentes
-- Esperado: SUCESSO (3 linhas inseridas)
-- O log_reserva deve receber 3 linhas com operacao = 'INSERT'
-- =====================================================================
INSERT INTO reserva (usuario_id, sala_id, periodo, qtd_pessoas)
VALUES (1, 1, tstzrange('2026-12-11 08:00-03', '2026-12-11 10:00-03', '[)'), 10);

INSERT INTO reserva (usuario_id, sala_id, periodo, qtd_pessoas)
VALUES (1, 1, tstzrange('2026-12-12 08:00-03', '2026-12-12 10:00-03', '[)'), 10);

INSERT INTO reserva (usuario_id, sala_id, periodo, qtd_pessoas)
VALUES (1, 1, tstzrange('2026-12-13 08:00-03', '2026-12-13 10:00-03', '[)'), 10);


-- =====================================================================
-- TESTE 6: quarta reserva ativa futura do mesmo usuário
-- Esperado: ERRO [P0001]
--   "O usuário já possui 3 reservas ativas futuras (limite: 3)."
-- =====================================================================
INSERT INTO reserva (usuario_id, sala_id, periodo, qtd_pessoas)
VALUES (1, 1, tstzrange('2026-12-14 08:00-03', '2026-12-14 10:00-03', '[)'), 10);


-- =====================================================================
-- TESTE 7: cancelamento (soft delete) da reserva de 11/12
-- A reserva é localizada pelo período, não pelo id.
-- Esperado: SUCESSO (1 linha atualizada)
-- O log_reserva deve receber 1 linha com operacao = 'CANCELAMENTO'
-- =====================================================================
UPDATE reserva
SET status = 'CANCELADA'
WHERE usuario_id = 1
  AND status = 'ATIVA'
  AND lower(periodo) = '2026-12-11 08:00-03'::timestamptz;

SELECT id, reserva_id, operacao, ocorrido_em
FROM log_reserva
ORDER BY id;
-- Esperado: 3 linhas INSERT + 1 linha CANCELAMENTO
-- (os ids podem ter "buracos": o SERIAL consome número mesmo
--  quando o INSERT falha)


-- =====================================================================
-- TESTE 8: cancelamento libera o horário
-- Os EXCLUDE só consideram reservas com status = 'ATIVA', então o mesmo
-- período da reserva cancelada no teste 7 pode ser reservado de novo.
-- O usuário tem agora 2 ativas futuras, então o limite de 3 não barra.
-- Esperado: SUCESSO
-- =====================================================================
INSERT INTO reserva (usuario_id, sala_id, periodo, qtd_pessoas)
VALUES (1, 1, tstzrange('2026-12-11 08:00-03', '2026-12-11 10:00-03', '[)'), 10);


-- =====================================================================
-- TESTE 9: conflito de horário na mesma sala (EXCLUDE sem_conflito)
-- Usa o usuário 2 para o trigger de limite não barrar antes.
-- O período sobrepõe a reserva ATIVA do dia 12, 08h às 10h, sala 1.
-- Esperado: ERRO [23P01]
--   "conflicting key value violates exclusion constraint "sem_conflito""
--   (o campo Detalhe mostra a reserva existente que conflita)
-- =====================================================================
INSERT INTO reserva (usuario_id, sala_id, periodo, qtd_pessoas)
VALUES (2, 1, tstzrange('2026-12-12 09:00-03', '2026-12-12 11:00-03', '[)'), 10);


-- =====================================================================
-- TESTE 10: reservas adjacentes não conflitam (limites '[)')
-- Começa exatamente quando a reserva de 08h às 10h termina.
-- Esperado: SUCESSO
-- =====================================================================
INSERT INTO reserva (usuario_id, sala_id, periodo, qtd_pessoas)
VALUES (2, 1, tstzrange('2026-12-12 10:00-03', '2026-12-12 12:00-03', '[)'), 10);


-- =====================================================================
-- TESTE 11: mesmo usuário em duas salas no mesmo horário
-- Execute os dois comandos separadamente.
-- 11a) Esperado: SUCESSO (usuário 2, sala 1, 10h às 12h do dia 15)
-- 11b) Esperado: ERRO [23P01]
--      "conflicting key value violates exclusion constraint
--       "usuario_sem_conflito""
--      (usuário 2, sala 2, 11h às 13h do mesmo dia: sobrepõe a 11a
--       mesmo sendo outra sala, que está livre)
-- =====================================================================
INSERT INTO reserva (usuario_id, sala_id, periodo, qtd_pessoas)
VALUES (2, 1, tstzrange('2026-12-15 10:00-03', '2026-12-15 12:00-03', '[)'), 10);

INSERT INTO reserva (usuario_id, sala_id, periodo, qtd_pessoas)
VALUES (2, 2, tstzrange('2026-12-15 11:00-03', '2026-12-15 13:00-03', '[)'), 10);


-- =====================================================================
-- TESTE 12: mesmo usuário, salas diferentes, horários adjacentes
-- Começa exatamente quando a reserva 11a termina ('[)' vale também
-- para a regra do usuário). O usuário 2 fica com 3 ativas futuras
-- (testes 10, 11a e este), exatamente no limite.
-- Esperado: SUCESSO
-- =====================================================================
INSERT INTO reserva (usuario_id, sala_id, periodo, qtd_pessoas)
VALUES (2, 2, tstzrange('2026-12-15 12:00-03', '2026-12-15 14:00-03', '[)'), 10);


-- =====================================================================
-- TESTE 13: reserva CONCLUIDA aparece nas views e no cálculo
-- Insere uma reserva passada já concluída (o trigger de regras só
-- valida reservas ATIVAS, então ela entra direto) e confere que:
--   a) a agenda daquele dia mostra a reserva com status CONCLUIDA;
--   b) a reserva CANCELADA do teste 7 NÃO aparece na agenda de 11/12;
--   c) a taxa de ocupação de novembro conta as 2 horas concluídas.
-- =====================================================================
INSERT INTO reserva (usuario_id, sala_id, periodo, qtd_pessoas, status)
VALUES (1, 1, tstzrange('2026-11-02 08:00-03', '2026-11-02 10:00-03', '[)'), 10, 'CONCLUIDA');

SELECT reserva_id, inicio, fim, responsavel, status
FROM v_agenda_dia
WHERE sala_id = 1 AND dia = '2026-11-02';
-- Esperado (a): 1 linha, status CONCLUIDA

SELECT reserva_id, status
FROM v_agenda_dia
WHERE sala_id = 1 AND dia = '2026-12-11';
-- Esperado (b): 1 linha, status ATIVA (a reserva do teste 8;
--               a CANCELADA do teste 7 não aparece)

SELECT taxa_ocupacao(1, '2026-11-01');
-- Esperado (c): 0.48   (2 h / (30 dias * 14 h) * 100 = 0,476...)


-- =====================================================================
-- CONFERÊNCIA FINAL
-- =====================================================================
SELECT id, usuario_id, sala_id, periodo, status
FROM reserva
ORDER BY id;
-- Esperado: 1 CANCELADA (11/12, a original), 1 CONCLUIDA (02/11)
--           e as demais ATIVAS

SELECT operacao, count(*) AS qtd
FROM log_reserva
GROUP BY operacao
ORDER BY operacao;
-- Esperado: CANCELAMENTO = 1 ; INSERT = 8
-- (INSERTs bem-sucedidos: testes 3, 4, 5, 8, 10, 11a, 12 e 13)