# Sistema de Reserva de Salas e Laboratórios

Projeto final de **Banco de Dados I** (2026.2).

Sistema para reservar salas e laboratórios de uma instituição. A aplicação de terminal é só uma
"casca": **toda a regra de negócio está no PostgreSQL**, em constraints, triggers, functions,
views e permissões. A aplicação lê views, chama functions e mostra ao usuário a mensagem de erro
que o banco devolver, sem validar nada por conta própria.

**Integrantes:**
- Kawane Pedro Antas Siqueira
- Murilo José Passos Lima

---

## Sumário

1. [Estrutura do repositório](#estrutura-do-repositório)
2. [Como rodar](#como-rodar)
3. [Regras de negócio](#regras-de-negócio)
4. [Como cada requisito foi atendido](#como-cada-requisito-foi-atendido)
5. [Arquivos auxiliares](#arquivos-auxiliares)

---

## Estrutura do repositório

```
bdi-projeto/
├── sql/
│   ├── 00_reset.sql                  apaga e recria o schema public (banco limpo)
│   ├── 01_schema.sql                 tabelas, ENUMs, constraints e EXCLUDE
│   ├── 02_triggers.sql               trigger de auditoria e trigger de regras de negócio
│   ├── 03_functions.sql              criar_reserva, cancelar_reserva e procedure de manutenção
│   ├── 04_seed.sql                   dados de teste (300 usuários, 20 salas, ~12 mil reservas)
│   ├── 05_views.sql                  views, function taxa_ocupacao e materialized view
│   ├── 06_roles.sql                  role app_reservas e permissões
│   ├── 07_indices.sql                2 índices de desempenho
│   ├── 08_consultas_analiticas.sql   5 consultas analíticas
│   ├── 99_explain.sql                experimento EXPLAIN ANALYZE (antes/depois dos índices)
│   └── 99_testes.sql                 testes das triggers, constraints e views
├── app/
│   ├── app.py                        aplicação de terminal (Python + psycopg 3)
│   └── requirements.txt
├── docs/
│   ├── DER_conceitual.pdf            DER conceitual
│   ├── DER lógico.pdf                DER lógico
│   ├── Dicionario.pdf                dicionário de dados
│   ├── 3FN.md                        justificativa da 3ª forma normal
│   ├── on_delete.md                  justificativa de cada ON DELETE
│   ├── consultas_analiticas.md       as 5 consultas com resultados e interpretação
│   ├── analise_explain.md            análise dos índices (EXPLAIN ANALYZE antes/depois)
│   ├── resultado_explain.txt         saída completa do 99_explain.sql
│   ├── concorrencia.md               demonstração com duas sessões simultâneas
│   └── images/                       prints da concorrência e do EXPLAIN
├── .env.example                      modelo do arquivo de configuração da aplicação
└── README.md
```

---

## Como rodar

### Pré-requisitos

- PostgreSQL 14 ou mais recente, com o pacote de extensões (`postgresql-contrib`, que traz o `btree_gist`)
- Python 3.8 ou mais recente

### 1. Criar o banco

```bash
psql -U postgres -h localhost -c "CREATE DATABASE reservas"
```

### 2. Rodar os scripts, em ordem

A ordem importa: cada arquivo depende dos anteriores.

**Linux / macOS (bash):**
```bash
for f in 01_schema 02_triggers 03_functions 04_seed 05_views 06_roles 07_indices; do
  psql -U postgres -h localhost -d reservas -v ON_ERROR_STOP=1 -P pager=off -f sql/$f.sql || break
done
```

**Windows (PowerShell):**
```powershell
foreach ($f in "01_schema","02_triggers","03_functions","04_seed","05_views","06_roles","07_indices") {
  psql -U postgres -h localhost -d reservas -v ON_ERROR_STOP=1 -P pager=off -f "sql/$f.sql"
  if ($LASTEXITCODE -ne 0) { break }
}
```

O `ON_ERROR_STOP=1` faz o `psql` parar no primeiro erro, e o laço para junto, em vez de seguir
rodando os outros arquivos por cima de um banco incompleto.

Para não digitar a senha a cada arquivo, defina antes `export PGPASSWORD=sua_senha` (bash) ou
`$env:PGPASSWORD="sua_senha"` (PowerShell). A variável vale só para aquele terminal.

### 3. Recriar do zero

Para apagar tudo e começar de novo, rode o `00_reset.sql` e repita o passo 2:

```bash
psql -U postgres -h localhost -d reservas -f sql/00_reset.sql
```

> As datas do seed são **relativas ao dia em que ele roda**: reservas nos últimos 180 dias e nos
> próximos 14. Antes de uma demonstração, recrie o banco no mesmo dia, para que as reservas
> futuras continuem futuras.

### 4. Rodar a aplicação

```bash
cp .env.example .env             # Windows: copy .env.example .env
python3 -m venv .venv
source .venv/bin/activate        # Windows: .venv\Scripts\activate
pip install -r app/requirements.txt
python app/app.py
```

O `.env` já vem configurado para conectar como **`app_reservas`**, a role criada no
`06_roles.sql`. O `.env` fica fora do Git (está no `.gitignore`), e cada pessoa pode ajustar o seu.

```
DB_HOST=localhost
DB_PORT=5432
DB_NAME=reservas
DB_USER=app_reservas
DB_PASSWORD=app_reservas_123
```

### 5. Rodar as consultas analíticas

```bash
psql -U postgres -h localhost -d reservas -P pager=off -f sql/08_consultas_analiticas.sql
```

### Tarefas de manutenção (como `postgres`)

```sql
-- marca como CONCLUIDA as reservas ATIVAS que já terminaram
CALL finalizar_reservas_passadas();

-- atualiza o relatório de ocupação (a materialized view não se atualiza sozinha)
REFRESH MATERIALIZED VIEW CONCURRENTLY mv_ocupacao_mensal;
```

---

## Regras de negócio

| Regra | Onde está | Mecanismo |
|---|---|---|
| A mesma sala não pode ter duas reservas ativas com horários sobrepostos | `01_schema.sql` | `EXCLUDE` `sem_conflito` |
| O mesmo usuário não pode estar em duas salas ao mesmo tempo | `01_schema.sql` | `EXCLUDE` `usuario_sem_conflito` |
| Período válido: não vazio, com início e fim definidos | `01_schema.sql` | `CHECK` |
| Uma reserva dura no máximo **2 horas** | `02_triggers.sql` | trigger `trg_valida_reserva` |
| A quantidade de pessoas não pode passar da capacidade da sala | `02_triggers.sql` | trigger `trg_valida_reserva` |
| Cada usuário tem no máximo **3 reservas ativas futuras** | `02_triggers.sql` | trigger `trg_valida_reserva` + `pg_advisory_xact_lock` |
| Não é possível reservar no passado | `03_functions.sql` | `criar_reserva` |
| Reservas só das **08h às 22h**, começando e terminando no mesmo dia | `03_functions.sql` | `criar_reserva` |
| Usuário e sala precisam existir; o fim precisa ser depois do início | `03_functions.sql` | `criar_reserva` |
| Só quem fez a reserva pode cancelá-la | `03_functions.sql` | `cancelar_reserva` |
| Só reservas `ATIVA` que ainda não terminaram podem ser canceladas | `03_functions.sql` | `cancelar_reserva` |

Reservas em sequência (por exemplo, 10h–12h e 12h–13h) **não** são conflito: o período é
`tstzrange` no formato `[início, fim)`, fechado no início e aberto no fim, então o instante de
término de uma reserva não pertence a ela.

---

## Como cada requisito foi atendido

### 1. Aplicação

| Requisito | Como foi feito |
|---|---|
| Aplicação simples (CLI ou web) | Aplicação de terminal em **Python** (`app/app.py`), com menu de 4 opções |
| Proibido ORM; SQL de verdade | Usa **psycopg 3** com SQL escrito à mão. Os valores vão como parâmetros (`%s`), separados do SQL, o que evita SQL injection |

### 2. As 4 funcionalidades

| # | Funcionalidade | Como a aplicação faz |
|---|---|---|
| 1 | Listar a agenda de uma sala em um dia | `SELECT` na view **`v_agenda_dia`**, filtrando por `sala_id` e `dia` |
| 2 | Criar reserva | `SELECT criar_reserva(usuario, sala, inicio, fim, pessoas)` |
| 3 | Cancelar reserva | `SELECT cancelar_reserva(reserva, usuario)` |
| 4 | Relatório de ocupação por sala no mês | `SELECT` na materialized view **`mv_ocupacao_mensal`**, filtrando por `mes` |

**A aplicação não valida nada:** conflito de horário, limite de reservas e capacidade são
verificados pelo banco. Quando o banco recusa uma operação, a aplicação faz `ROLLBACK` e mostra
apenas a mensagem do erro (`erro.diag.message_primary`).

**Banco populado para os testes:** o `04_seed.sql` cria 300 usuários (alunos, professores e
servidores), 20 salas (14 salas e 6 laboratórios), 8 recursos e cerca de 12 mil reservas.

### 3.1 Modelagem

| Requisito | Como foi feito |
|---|---|
| Mínimo de 5 tabelas | **6 tabelas:** `usuario`, `sala`, `recurso`, `sala_recurso` (N:N), `reserva` e `log_reserva` |
| DER conceitual e lógico | `docs/DER_conceitual.pdf` e `docs/DER lógico.pdf`; dicionário de dados em `docs/Dicionario.pdf` |
| Justificativa da 3FN | `docs/3FN.md`, que analisa 1FN, 2FN e 3FN tabela por tabela |

Algumas decisões da modelagem:
- **`reserva` é uma entidade**, não um relacionamento N:N entre usuário e sala: o mesmo usuário
  reserva a mesma sala várias vezes, em horários diferentes, e a reserva tem ciclo de vida
  próprio (status, cancelamento, auditoria). Por isso tem identificador próprio.
- **`quantidade` fica em `sala_recurso`**, porque é atributo do relacionamento: depende do par
  sala + recurso.
- **`periodo` é um único `tstzrange`** (início e fim juntos), o que permite usar o operador `&&`
  (sobreposição) no `EXCLUDE`.

### 3.2 Integridade declarativa

| Requisito | Como foi feito (`01_schema.sql`) |
|---|---|
| PK | `SERIAL PRIMARY KEY` em todas as tabelas; PK composta `(sala_id, recurso_id)` em `sala_recurso` |
| FK com ON DELETE justificado | `RESTRICT` em `reserva` (reserva é histórico) e em `sala_recurso.recurso_id`; `CASCADE` em `sala_recurso.sala_id` (o vínculo não existe sem a sala). `log_reserva` **sem FK**, de propósito, para o log sobreviver à reserva. Justificativa completa em `docs/on_delete.md` |
| UNIQUE | `usuario.email`, `sala.nome`, `recurso.nome` |
| NOT NULL | em todas as colunas obrigatórias |
| CHECK | `capacidade > 0`, `quantidade > 0`, `qtd_pessoas > 0` e período válido (não vazio, com início e fim definidos) |
| DOMAIN ou ENUM | **3 ENUMs:** `status_reserva` (`ATIVA`, `CANCELADA`, `CONCLUIDA`), `tipo_usuario` e `tipo_sala` |
| `EXCLUDE USING gist` + `tstzrange` | `sem_conflito`: `EXCLUDE USING gist (sala_id WITH =, periodo WITH &&) WHERE (status = 'ATIVA')` |

**Além do exigido:** um segundo `EXCLUDE`, o `usuario_sem_conflito`
(`usuario_id WITH =, periodo WITH &&`), impede que o mesmo usuário reserve duas salas no mesmo
horário.

O `WHERE (status = 'ATIVA')` faz as regras valerem só para reservas ativas. Assim, um horário que
teve uma reserva cancelada pode ser reservado de novo. A extensão `btree_gist` permite usar `=`
em colunas inteiras dentro do índice GiST.

### 3.3 Programação no banco

| Requisito | Como foi feito |
|---|---|
| Trigger (a): auditoria | **`trg_auditoria_reserva`** (`AFTER INSERT OR UPDATE`) grava em `log_reserva` a operação, a linha antes e depois (em JSONB), o usuário do banco (`session_user`) e a data e hora. Cancelamentos são registrados como `CANCELAMENTO`, separados dos demais `UPDATE` |
| Trigger (b): regra de negócio | **`trg_valida_reserva`** (`BEFORE INSERT OR UPDATE`) bloqueia reservas com mais de 2 h, com mais pessoas que a capacidade da sala e a 4ª reserva ativa futura do usuário |
| `criar_reserva(...)` que valida e insere em transação | `03_functions.sql`. Valida usuário, sala, início e fim, data no passado e horário de funcionamento; insere; e traduz os erros dos dois `EXCLUDE` para mensagens claras (usando `GET STACKED DIAGNOSTICS` para saber qual constraint barrou). A chamada é atômica: se qualquer passo falhar, nada é gravado |
| `taxa_ocupacao(sala, mes)` | `05_views.sql`. Devolve o percentual de ocupação: horas reservadas (`ATIVA` e `CONCLUIDA`) ÷ (dias do mês × 14 h) × 100 |
| `RAISE EXCEPTION` com mensagens claras | Todas as functions e a trigger de regras usam `RAISE EXCEPTION` com mensagens em português, que a aplicação apenas repassa |

**Além do exigido:**
- `cancelar_reserva(reserva, usuario)`, necessária para a funcionalidade 3. Usa `SELECT ... FOR UPDATE` para travar a reserva entre a validação e a alteração.
- Procedure **`finalizar_reservas_passadas()`**, que marca como `CONCLUIDA` as reservas ativas que já terminaram.

**Concorrência no limite de 3:** a trigger usa `pg_advisory_xact_lock(usuario_id)` antes de
contar as reservas do usuário. Assim, duas sessões do mesmo usuário não conseguem contar ao
mesmo tempo e passar as duas do limite.

### 3.4 Consultas e desempenho

| Requisito | Como foi feito |
|---|---|
| 2 views | **`v_agenda_dia`** (agenda de uma sala por dia, sem as canceladas) e **`v_reservas_usuario`** (todas as reservas de cada usuário), em `05_views.sql` |
| 1 materialized view | **`mv_ocupacao_mensal`**: uma linha por sala e mês, com total de reservas, horas reservadas e taxa de ocupação. Tem índice único para permitir `REFRESH ... CONCURRENTLY` |
| 5 consultas analíticas documentadas | `sql/08_consultas_analiticas.sql`, documentadas em `docs/consultas_analiticas.md` (tabela abaixo) |
| Pelo menos 10 mil reservas com `generate_series`/`random()` | `04_seed.sql` gera **cerca de 12 mil reservas** (detalhes abaixo) |
| 2 índices + EXPLAIN ANALYZE antes e depois | `07_indices.sql`; experimento em `99_explain.sql`; prints e análise em `docs/analise_explain.md` |

**As 5 consultas analíticas:**

| # | Pergunta | Técnicas |
|---|---|---|
| 1 | Quantas reservas cada tipo de usuário fez em cada tipo de sala? | JOIN, GROUP BY, **HAVING** |
| 2 | Quais usuários cancelam acima da média? | JOIN, GROUP BY, HAVING, **subconsulta** |
| 3 | Como as horas reservadas evoluem mês a mês? | JOIN, **CTE**, window function **`LAG`** |
| 4 | Quais as 3 salas mais usadas de cada mês? | JOIN, CTE, window function **`RANK() OVER`** |
| 5 | Como as reservas se distribuem nos dias da semana? | subconsulta no FROM, window function **`SUM() OVER`** |

**Como o seed gera as reservas sem quebrar as regras do próprio banco:** as triggers e os
`EXCLUDE` continuam ligados durante o seed. Por isso, as reservas são montadas numa **grade**:
cada dia tem 7 blocos de 2 h por sala (08–10, 10–12, ..., 20–22), cada reserva começa no início
de um bloco e dura 1 ou 2 h, e assim **duas reservas da mesma sala nunca se sobrepõem**. As
células da grade são sorteadas com `random()`, com mais chance nos dias úteis. Os usuários são
distribuídos em rodízio sobre uma lista embaralhada, o que impede o mesmo usuário em duas salas
ao mesmo tempo, e as reservas futuras são limitadas para ninguém passar de 3 ativas. As CTEs do
seed são `MATERIALIZED` para que cada sorteio seja calculado uma vez só.

**Os 2 índices:**

| Índice | Consulta que atende | Resultado |
|---|---|---|
| `idx_reserva_usuario` em `reserva(usuario_id)` | reservas de um usuário (`v_reservas_usuario`) | `Seq Scan` → `Bitmap Index Scan`; tempo 4,2 vezes menor |
| `idx_reserva_sala_dia` em `reserva(sala_id, dia local)` (índice de expressão) | agenda de uma sala em um dia (`v_agenda_dia`) | `Seq Scan` → `Bitmap Index Scan`; páginas lidas caíram cerca de 98% |

Os índices GiST criados pelos `EXCLUDE` não atendem a essas consultas porque são **parciais**
(só reservas `ATIVA`), e as duas consultas também mostram reservas `CONCLUIDA`. A análise
completa, com os prints, está em `docs/analise_explain.md`.

### 3.5 Transações, concorrência e segurança

| Requisito | Como foi feito |
|---|---|
| Duas sessões simultâneas sem conseguir reservar o mesmo horário | `docs/concorrencia.md`, com roteiro e prints de 3 cenários |
| Role `app_reservas` só com EXECUTE nas functions e SELECT nas views | `06_roles.sql` |

**Demonstração de concorrência** (duas sessões `psql` conectadas como `app_reservas`):
1. **A confirma e B falha:** a sessão B fica esperando a sessão A terminar. Quando A dá `COMMIT`, B recebe `Esta sala já está reservada nesse horário.`
2. **A desiste e B consegue:** quando A dá `ROLLBACK`, B destrava e cria a reserva.
3. **O mesmo usuário em duas salas:** B recebe `Você já tem outra reserva nesse horário.`

A sessão B **espera** porque a reserva de A ainda não foi confirmada, e o banco só pode decidir
se há conflito depois que A confirmar ou desistir. É o `EXCLUDE` que garante isso, sem nenhuma
ajuda da aplicação.

**Role `app_reservas`:**
- `REVOKE ALL` nas 6 tabelas, para que a role não tenha nenhum acesso direto.
- `REVOKE EXECUTE ... FROM PUBLIC` nas functions e na procedure, porque o PostgreSQL libera a execução de toda function nova para todos os usuários.
- `GRANT EXECUTE` em `criar_reserva`, `cancelar_reserva` e `taxa_ocupacao`.
- `GRANT SELECT` em `v_agenda_dia`, `v_reservas_usuario` e `mv_ocupacao_mensal`.
- O fuso horário da role é fixado em `America/Fortaleza`.

A aplicação consegue criar e cancelar reservas sem acesso às tabelas porque as functions são
**`SECURITY DEFINER`**: rodam com as permissões do dono (`postgres`), e não de quem as chama.
Por segurança, elas também fixam o `search_path`. As views rodam com as permissões do dono da
view. Com isso, a aplicação só consegue fazer o que a "API" do banco permite (princípio do menor
privilégio).

---

## Arquivos auxiliares

| Arquivo | Para que serve |
|---|---|
| `sql/00_reset.sql` | Apaga e recria o schema `public`, deixando o banco vazio |
| `sql/99_testes.sql` | Testes das triggers, dos `EXCLUDE` e das views num banco **sem o seed**. Os testes que devem falhar precisam ser rodados um por um (instruções no próprio arquivo) |
| `sql/99_explain.sql` | Remove os índices, mede o "antes", recria os índices e mede o "depois". **Não** faz parte da criação do banco |
