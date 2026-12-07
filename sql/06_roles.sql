-- 06_roles.sql — Role da aplicação e permissões


-- 1) Cria a role (só se ainda não existir)
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'app_reservas') THEN
    CREATE ROLE app_reservas LOGIN PASSWORD 'app_reservas_123';
  END IF;
END
$$;


ALTER ROLE app_reservas SET timezone = 'America/Fortaleza';


-- 2) Tira qualquer permissão nas tabelas
REVOKE ALL ON usuario, sala, recurso, sala_recurso, reserva, log_reserva
FROM app_reservas, PUBLIC;


-- 3) Tira o EXECUTE "de todo mundo" das functions
REVOKE EXECUTE ON FUNCTION
  criar_reserva(INT, INT, TIMESTAMPTZ, TIMESTAMPTZ, INT),
  cancelar_reserva(INT, INT),
  taxa_ocupacao(INT, DATE),
  fn_auditoria_reserva(),
  fn_valida_reserva()
FROM PUBLIC;

-- a procedure de manutenção é só do administrador
REVOKE EXECUTE ON PROCEDURE finalizar_reservas_passadas() FROM PUBLIC;


-- 4) Deixa a role conectar no banco e enxergar o schema public
DO $$
BEGIN
  EXECUTE format('GRANT CONNECT ON DATABASE %I TO app_reservas', current_database());
END
$$;
GRANT USAGE ON SCHEMA public TO app_reservas;


-- 5) O que a aplicação pode usar
GRANT EXECUTE ON FUNCTION
  criar_reserva(INT, INT, TIMESTAMPTZ, TIMESTAMPTZ, INT),
  cancelar_reserva(INT, INT),
  taxa_ocupacao(INT, DATE)
TO app_reservas;

GRANT SELECT ON v_agenda_dia, v_reservas_usuario, mv_ocupacao_mensal
TO app_reservas;