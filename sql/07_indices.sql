-- =====================================================================
-- 07_indices.sql — Índices de desempenho
--
-- Rodar depois de 05_views.sql (e do seed, para as estatísticas):
--   psql -U postgres -h localhost -d reservas -f sql/07_indices.sql
--
-- OS ÍNDICES QUE JÁ EXISTEM (criados pelas constraints, não pelo arquivo):
--   * reserva_pkey            -> (id)
--   * sem_conflito            -> GiST (sala_id, periodo) WHERE status = 'ATIVA'
--   * usuario_sem_conflito    -> GiST (usuario_id, periodo) WHERE status = 'ATIVA'
--   Os dois GiST são PARCIAIS: só servem a consultas que filtrem
--   status = 'ATIVA'. As consultas abaixo não filtram assim.
-- =====================================================================


-- ---------------------------------------------------------------------
-- Índice 1: reservas de um usuário
--
-- Atende:  v_reservas_usuario WHERE usuario_id = ?   (o usuário vendo todas
--          as suas reservas, de qualquer status).
-- Motivo:  no PostgreSQL, chave estrangeira NÃO cria índice
--          automaticamente. Sem ele, buscar por usuario_id lê a tabela
--          inteira (Seq Scan).
-- Obs.:    a contagem do trigger fn_valida_reserva (status = 'ATIVA') talvez
--          já seja atendida pelo GiST parcial usuario_sem_conflito; isso não
--          foi medido.
-- ---------------------------------------------------------------------
CREATE INDEX IF NOT EXISTS idx_reserva_usuario
  ON reserva (usuario_id);


-- ---------------------------------------------------------------------
-- Índice 2: agenda de uma sala em um dia
--
-- Atende:  v_agenda_dia WHERE sala_id = ? AND dia = ?
-- Motivo:  a agenda inclui reservas CONCLUIDA, então o GiST parcial
--          (só ATIVA) não serve; e o filtro por dia é feito sobre uma
--          EXPRESSÃO de lower(periodo), que um índice comum em periodo
--          não atende.
-- ATENÇÃO: a expressão abaixo precisa ser IDÊNTICA à da view
--          v_agenda_dia (mesma conversão de fuso e o ::date), senão o
--          planner não reconhece o índice.
-- ---------------------------------------------------------------------
CREATE INDEX IF NOT EXISTS idx_reserva_sala_dia
  ON reserva (sala_id, ((lower(periodo) AT TIME ZONE 'America/Fortaleza')::date));


-- Atualiza as estatísticas para o planner considerar os índices novos
ANALYZE reserva;