-- =====================================================================
-- 04_seed.sql — Dados de teste
--
-- PARTE 1 : dados BASE
--   300 usuários, 20 salas (14 salas + 6 laboratórios), 8 recursos e
--   os recursos de cada sala.
-- PARTE 2 : RESERVAS (cerca de 12 mil)
--   ~11,9 mil reservas passadas (CONCLUIDA ou CANCELADA) nos últimos
--   180 dias e ~500 reservas futuras (ATIVA ou CANCELADA) nos próximos
--   14 dias.
--
-- Rodar DEPOIS de 01_schema, 02_triggers e 03_functions, e ANTES de
-- 05_views (a materialized view já nasce calculada com estes dados):
--   psql -U postgres -h localhost -d reservas -f sql/04_seed.sql
-- =====================================================================

SELECT setseed(0.42);

-- ---------------------------------------------------------------------
-- Usuários: 240 alunos, 45 professores, 15 servidores
-- O e-mail usa o número do usuário para garantir que seja único (UNIQUE).
-- ---------------------------------------------------------------------
INSERT INTO usuario (nome, email, tipo)
SELECT
  (ARRAY['Ana','Bruno','Carla','Daniel','Eduarda','Felipe','Gabriela','Hugo',
         'Isabela','João','Larissa','Lucas','Mariana','Nicolas','Olívia','Pedro',
         'Rafaela','Samuel','Tatiane','Vitor'])[1 + floor(random() * 20)::int]
  || ' ' ||
  (ARRAY['Silva','Souza','Oliveira','Santos','Lima','Pereira','Costa','Almeida',
         'Ferreira','Araújo','Barbosa','Cavalcanti','Rocha','Medeiros','Nóbrega'])[1 + floor(random() * 15)::int],
  'usuario' || g || '@ufpb.br',
  (CASE WHEN g <= 240 THEN 'ALUNO'
        WHEN g <= 285 THEN 'PROFESSOR'
        ELSE 'SERVIDOR' END)::tipo_usuario
FROM generate_series(1, 300) AS g;

-- ---------------------------------------------------------------------
-- Salas: Sala 101–107 (bloco A) e 201–207 (bloco B)
-- ---------------------------------------------------------------------
INSERT INTO sala (nome, tipo, capacidade, localizacao)
SELECT
  'Sala ' || (100 * (1 + (g - 1) / 7) + (g - 1) % 7 + 1),
  'SALA'::tipo_sala,
  (ARRAY[30, 40, 45, 50, 60])[1 + floor(random() * 5)::int],
  'Bloco ' || chr(65 + (g - 1) / 7) || ', ' || (1 + (g - 1) % 2) || 'º andar'
FROM generate_series(1, 14) AS g;

-- Laboratórios 01–06
INSERT INTO sala (nome, tipo, capacidade, localizacao)
SELECT
  'Laboratório ' || lpad(g::text, 2, '0'),
  'LABORATORIO'::tipo_sala,
  (ARRAY[20, 25, 30, 40])[1 + floor(random() * 4)::int],
  'Bloco de Informática, ' || (1 + (g - 1) / 3) || 'º andar'
FROM generate_series(1, 6) AS g;

-- ---------------------------------------------------------------------
-- Recursos
-- ---------------------------------------------------------------------
INSERT INTO recurso (nome, descricao) VALUES
  ('Projetor',              'Projetor multimídia com entrada HDMI'),
  ('Computador',            'Desktop com Linux e Windows'),
  ('Ar-condicionado',       'Split 18.000 BTUs'),
  ('Quadro branco',         'Quadro para pincel'),
  ('Lousa digital',         'Tela interativa touch de 75"'),
  ('Caixa de som',          'Som ambiente com microfone sem fio'),
  ('Webcam',                'Câmera para aulas híbridas'),
  ('Bancada de eletrônica', 'Bancada com osciloscópio e fonte');

-- ---------------------------------------------------------------------
-- Recursos de cada sala (tabela associativa sala_recurso)
-- ---------------------------------------------------------------------

-- Toda sala tem projetor, quadro branco e 1 ou 2 aparelhos de ar
INSERT INTO sala_recurso (sala_id, recurso_id, quantidade)
SELECT s.id, r.id,
       CASE WHEN r.nome = 'Ar-condicionado' THEN 1 + floor(random() * 2)::int ELSE 1 END
FROM sala s
JOIN recurso r ON r.nome IN ('Projetor', 'Ar-condicionado', 'Quadro branco');

-- Laboratórios: um computador por lugar
INSERT INTO sala_recurso (sala_id, recurso_id, quantidade)
SELECT s.id, r.id, s.capacidade
FROM sala s
JOIN recurso r ON r.nome = 'Computador'
WHERE s.tipo = 'LABORATORIO';

-- Extras sorteados (~35% das combinações sala × recurso extra)
INSERT INTO sala_recurso (sala_id, recurso_id, quantidade)
SELECT s.id, r.id, 1
FROM sala s
JOIN recurso r ON r.nome IN ('Lousa digital', 'Caixa de som', 'Webcam', 'Bancada de eletrônica')
WHERE random() < 0.35;

-- ---------------------------------------------------------------------
-- PARTE 2 — RESERVAS
--
-- Por que não sortear horários soltos? Com 20 salas e 300 usuários, o
-- random() puro geraria muitos conflitos nos dois EXCLUDE (sala e
-- usuário). Então o seed é montado SEM conflito por construção:
--
--   * Grade: cada dia tem 7 blocos de 2 h por sala (08-10, 10-12, ...,
--     20-22). Cada reserva começa no início de um bloco e dura 1 ou 2 h,
--     então nunca ultrapassa o bloco: duas reservas da mesma sala nunca
--     se sobrepõem, e a duração respeita o limite de 2 h do trigger.
--   * Sorteio: cada célula (dia x bloco x sala) é sorteada com uma
--     probabilidade; dias úteis são mais ocupados que fins de semana.
--   * Usuários: as células sorteadas são numeradas (rn) em ordem de
--     dia, bloco e sala, e o usuário é o rn-ésimo de uma lista
--     embaralhada (módulo 300). Como cada bloco tem no máximo 20 salas,
--     as reservas simultâneas caem em usuários diferentes: ninguém fica
--     em duas salas ao mesmo tempo (constraint usuario_sem_conflito).
--   * Limite de 3 ativas futuras: as reservas futuras são cortadas em
--     no máximo 3 x (nº de usuários), e com o rodízio pelo módulo cada
--     usuário recebe no máximo 3.
--   * Status: passado = CONCLUIDA (92%) ou CANCELADA (8%);
--             futuro  = ATIVA (88%) ou CANCELADA (12%).
--     Hoje (deslocamento 0) fica de fora, para nenhuma reserva ficar
--     "meio passada". As datas são relativas a CURRENT_DATE: a estrutura
--     é sempre a mesma, mas as datas mudam conforme o dia da execução.
--   * qtd_pessoas fica entre 30% e 100% da capacidade da sala.
--   * Os triggers (auditoria e validação) disparam normalmente: o
--     log_reserva também recebe uma linha por reserva inserida.
-- ---------------------------------------------------------------------
WITH celulas AS MATERIALIZED (
  SELECT
    CURRENT_DATE + g.deslocamento      AS dia,
    h.slot                             AS slot,
    s.id                               AS sala_id,
    s.capacidade                       AS capacidade,
    (g.deslocamento > 0)               AS futuro,
    (1 + floor(random() * 2))::int     AS horas,     -- 1 ou 2 horas
    random()                           AS sorteio    -- sorteio de ocupação da célula
  FROM generate_series(-180, 14) AS g(deslocamento)
  CROSS JOIN generate_series(0, 6) AS h(slot)
  CROSS JOIN sala s
  WHERE g.deslocamento <> 0
),
-- ATENÇÃO: o random() fica na lista de colunas acima (avaliado uma vez por
-- célula) e é comparado aqui. Escrever "WHERE random() < CASE ... g.deslocamento"
-- no CTE anterior fazia o PostgreSQL aplicar o sorteio uma vez por DIA (a
-- condição só enxerga a coluna do dia): cada dia saía 100% ocupado ou vazio.
numeradas AS MATERIALIZED (
  SELECT c.*,
         row_number() OVER (PARTITION BY c.futuro
                            ORDER BY c.dia, c.slot, c.sala_id) AS rn
  FROM celulas c
  WHERE c.sorteio < CASE
          WHEN c.futuro AND extract(isodow FROM c.dia) >= 6 THEN 0.10
          WHEN c.futuro                                     THEN 0.30
          WHEN extract(isodow FROM c.dia) >= 6              THEN 0.15
          ELSE 0.60
        END
),
embaralhados AS MATERIALIZED (
  SELECT id,
         row_number() OVER (ORDER BY random()) AS pos,
         count(*)     OVER ()                  AS total
  FROM usuario
),
base AS MATERIALIZED (
  SELECT
    u.id AS usuario_id,
    n.sala_id,
    n.capacidade,
    n.futuro,
    n.horas,
    (n.dia + make_interval(hours => 8 + 2 * n.slot)) AT TIME ZONE 'America/Fortaleza' AS inicio
  FROM numeradas n
  JOIN embaralhados u ON u.pos = ((n.rn - 1) % u.total) + 1
  WHERE NOT n.futuro OR n.rn <= 3 * u.total
)
INSERT INTO reserva (usuario_id, sala_id, periodo, qtd_pessoas, status, criada_em)
SELECT
  b.usuario_id,
  b.sala_id,
  tstzrange(b.inicio, b.inicio + b.horas * INTERVAL '1 hour', '[)'),
  LEAST(b.capacidade, GREATEST(1, ceil(b.capacidade * (0.3 + random() * 0.7))::int)),
  (CASE
     WHEN NOT b.futuro THEN CASE WHEN random() < 0.08 THEN 'CANCELADA' ELSE 'CONCLUIDA' END
     ELSE                   CASE WHEN random() < 0.12 THEN 'CANCELADA' ELSE 'ATIVA' END
   END)::status_reserva,
  LEAST(now(), b.inicio - (1 + random() * 13) * INTERVAL '1 day')
FROM base b;

-- Atualiza as estatísticas do planner (importante para o EXPLAIN ANALYZE)
ANALYZE;

-- ---------------------------------------------------------------------
-- Conferência
-- ---------------------------------------------------------------------
SELECT 'usuarios' AS tabela, count(*) FROM usuario
UNION ALL SELECT 'salas', count(*) FROM sala
UNION ALL SELECT 'recursos', count(*) FROM recurso
UNION ALL SELECT 'sala_recurso', count(*) FROM sala_recurso
UNION ALL SELECT 'reservas', count(*) FROM reserva
UNION ALL SELECT 'log_reserva', count(*) FROM log_reserva;
-- Esperado: usuarios 300 | salas 20 | recursos 8 | sala_recurso ~94
--           reservas >= 10000 (cerca de 12 mil) | log_reserva = reservas

SELECT status,
       count(*)                          AS qtd,
       min(lower(periodo))::date         AS primeira,
       max(lower(periodo))::date         AS ultima
FROM reserva
GROUP BY status
ORDER BY status;
-- Esperado: ATIVA (só futuras), CANCELADA (passadas e futuras),
--           CONCLUIDA (só passadas)

SELECT max(qtd) AS maximo_ativas_futuras_por_usuario
FROM (
  SELECT count(*) AS qtd
  FROM reserva
  WHERE status = 'ATIVA' AND lower(periodo) > now()
  GROUP BY usuario_id
) t;
-- Esperado: 3 ou menos

SELECT min(qtd) AS minimo_no_dia, max(qtd) AS maximo_no_dia, count(*) AS dias_com_reserva
FROM (
  SELECT (lower(periodo) AT TIME ZONE 'America/Fortaleza')::date AS dia, count(*) AS qtd
  FROM reserva
  GROUP BY 1
) t;
-- Esperado: maximo_no_dia bem abaixo de 140 (cerca de 100) e a maioria dos
-- dias (cerca de 190 de 194) com reservas. Se maximo_no_dia = 140, o sorteio
-- voltou a ser aplicado por dia.