-- =====================================================
-- CRIAR RESERVA
-- Uso: SELECT criar_reserva(usuario, sala, inicio, fim, pessoas);
-- Retorna o id da reserva criada.
-- =====================================================

CREATE OR REPLACE FUNCTION criar_reserva(
  p_usuario_id  INT,
  p_sala_id     INT,
  p_inicio      TIMESTAMPTZ,
  p_fim         TIMESTAMPTZ,
  p_qtd_pessoas INT
)
RETURNS INT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_id INT;
  v_constraint TEXT;
BEGIN
  -- 1) o usuário existe?
  IF NOT EXISTS (SELECT 1 FROM usuario WHERE id = p_usuario_id) THEN
    RAISE EXCEPTION 'Usuário % não encontrado.', p_usuario_id;
  END IF;

  -- 2) a sala existe?
  IF NOT EXISTS (SELECT 1 FROM sala WHERE id = p_sala_id) THEN
    RAISE EXCEPTION 'Sala % não encontrada.', p_sala_id;
  END IF;

  -- 3) o fim é depois do início?
  IF p_fim <= p_inicio THEN
    RAISE EXCEPTION 'O horário de término deve ser depois do horário de início.';
  END IF;

  -- 4) não pode reservar no passado
  IF p_inicio <= now() THEN
    RAISE EXCEPTION 'Não é possível reservar um horário que já passou.';
  END IF;

  -- 5) só dentro do horário de funcionamento (08h às 22h, mesmo dia)
  IF (p_inicio AT TIME ZONE 'America/Fortaleza')::date <> (p_fim AT TIME ZONE 'America/Fortaleza')::date
     OR (p_inicio AT TIME ZONE 'America/Fortaleza')::time < '08:00'
     OR (p_fim    AT TIME ZONE 'America/Fortaleza')::time > '22:00' THEN
    RAISE EXCEPTION 'Fora do horário de funcionamento (08:00 às 22:00).';
  END IF;

  -- 6) insere a reserva
  BEGIN
    INSERT INTO reserva (usuario_id, sala_id, periodo, qtd_pessoas)
    VALUES (p_usuario_id, p_sala_id, tstzrange(p_inicio, p_fim, '[)'), p_qtd_pessoas)
    RETURNING id INTO v_id;
  EXCEPTION
    WHEN exclusion_violation THEN
      GET STACKED DIAGNOSTICS v_constraint = CONSTRAINT_NAME;
      IF v_constraint = 'usuario_sem_conflito' THEN
        RAISE EXCEPTION 'Você já tem outra reserva nesse horário.';
      ELSE
        RAISE EXCEPTION 'Esta sala já está reservada nesse horário.';
      END IF;
  END;

  RETURN v_id;
END;
$$;


-- =====================================================
-- CANCELAR RESERVA
-- Uso: SELECT cancelar_reserva(reserva, usuario);
-- =====================================================
CREATE OR REPLACE FUNCTION cancelar_reserva(
  p_reserva_id INT,
  p_usuario_id INT
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_reserva reserva%ROWTYPE;  
BEGIN

  SELECT * INTO v_reserva
  FROM reserva
  WHERE id = p_reserva_id
  FOR UPDATE;

  -- 1) a reserva existe?
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Reserva % não encontrada.', p_reserva_id;
  END IF;

  -- 2) só quem fez a reserva pode cancelar
  IF v_reserva.usuario_id <> p_usuario_id THEN
    RAISE EXCEPTION 'Somente o usuário que fez a reserva pode cancelá-la.';
  END IF;

  -- 3) só reserva ATIVA pode ser cancelada
  IF v_reserva.status <> 'ATIVA' THEN
    RAISE EXCEPTION 'A reserva % não pode ser cancelada porque está %.',
      p_reserva_id, v_reserva.status;
  END IF;

  -- 4) não dá para cancelar uma reserva que já terminou
  IF upper(v_reserva.periodo) <= now() THEN
    RAISE EXCEPTION 'A reserva % já terminou e não pode ser cancelada.', p_reserva_id;
  END IF;

  UPDATE reserva
  SET status = 'CANCELADA'
  WHERE id = p_reserva_id;
END;
$$;

-- =====================================================
-- FINALIZAR RESERVAS PASSADAS (procedure de manutenção)
-- Uso: CALL finalizar_reservas_passadas();
--
-- Nada no sistema muda uma reserva de ATIVA para CONCLUIDA
-- sozinho: uma reserva de hoje às 10h continua ATIVA depois
-- que termina. Esta procedure faz essa passagem para todas as
-- reservas ativas que já terminaram. Quem roda é o
-- administrador (postgres), por exemplo uma vez por dia.
--
-- Por que PROCEDURE e não FUNCTION? Procedure é chamada com
-- CALL e serve para executar uma ação, sem devolver resultado
-- numa consulta. Function é chamada dentro de um SELECT e
-- devolve um valor (como criar_reserva devolve o id).
--
-- O UPDATE dispara a trigger de auditoria (grava 'UPDATE' no
-- log). A trigger de validação ignora, porque o status novo
-- não é ATIVA.
-- =====================================================
CREATE OR REPLACE PROCEDURE finalizar_reservas_passadas()
LANGUAGE plpgsql
AS $$
DECLARE
  v_qtd INT;
BEGIN
  UPDATE reserva
  SET status = 'CONCLUIDA'
  WHERE status = 'ATIVA'
    AND upper(periodo) <= now();

  GET DIAGNOSTICS v_qtd = ROW_COUNT; 
  RAISE NOTICE '% reserva(s) marcada(s) como CONCLUIDA.', v_qtd;
END;
$$;