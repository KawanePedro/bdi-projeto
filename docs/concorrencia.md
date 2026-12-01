# Concorrência: duas sessões ao mesmo tempo

## Objetivo

Mostrar que o banco não deixa duas pessoas reservarem a mesma sala no mesmo horário, mesmo
quando as duas tentam exatamente ao mesmo tempo, e que a aplicação não precisa fazer nada para
isso.

Quem garante isso são as constraints `EXCLUDE` do `01_schema.sql`:

- `sem_conflito`: a mesma sala não pode ter duas reservas ativas com horários sobrepostos;
- `usuario_sem_conflito`: o mesmo usuário não pode ter duas reservas ativas com horários sobrepostos.

### Por que a aplicação não poderia fazer essa checagem?

Se a aplicação fizesse "SELECT para ver se o horário está livre e, se estiver, INSERT", haveria
uma condição de corrida: as duas sessões fazem o SELECT ao mesmo tempo, as duas veem o horário
livre e as duas inserem. A constraint fecha essa brecha, porque a checagem acontece dentro do
próprio INSERT, no banco.

## Preparação

1. Recriar o banco do zero com os arquivos `01` a `06` (inclusive o seed).
2. Escolher uma **data depois do período do seed**, para não esbarrar nas reservas dele
   (o seed vai até 14 dias para frente, 2026-12-15). Por exemplo, daqui a 20 dias:

   ```bash
   date -d '+20 day' +%F
   ```
   Nos exemplos abaixo foram usadas as datas `2026-12-21` e `2026-12-23`.
3. Escolher usuários **sem reservas ativas futuras**. Como `postgres`:

   ```bash
   psql -U postgres -h localhost -d reservas
   ```

   ```sql
   SELECT u.id FROM usuario u
   WHERE NOT EXISTS (SELECT 1 FROM reserva r
                     WHERE r.usuario_id = u.id AND r.status = 'ATIVA'
                       AND lower(r.periodo) > now())
   ORDER BY u.id LIMIT 6;
   ```
   **Ao rodar, os usuários selecionados foram: 49, 64, 73, 95, 138 e 208.**

   ![alt text](images/1_concorrencia_usuarios.png)

4. Abrir **dois terminais** (Sessão A e Sessão B), os dois conectados como a role da aplicação:
   ```bash
   psql -U app_reservas -h localhost -d reservas
   ```
   Senha: `app_reservas_123`. Em cada um, rodar `\timing on` para ver quanto tempo cada comando levou.

---

## Cenário 1: A confirma (COMMIT) e B falha

| Passo | Sessão A | Sessão B |
|---|---|---|
| 1 | `BEGIN;` | |
| 2 | `SELECT criar_reserva(49, 1, '2026-12-21 14:00', '2026-12-21 16:00', 20);` → devolve o id. | |
| 3 | | `BEGIN;` |
| 4 | | `SELECT criar_reserva(64, 1, '2026-12-21 15:00', '2026-12-21 17:00', 15);` → **fica travado, esperando** |
| 5 | `COMMIT;` | |
| 6 | | destrava na hora: `ERROR: Esta sala já está reservada nesse horário.` |
| 7 | | `ROLLBACK;` |

Saída real:

![alt text](images/2_concorrencia_terminalA.png)
![alt text](images/3_concorrencia_terminalB.png)

**Resultado:** a Sessão A criou a reserva 12438. A Sessão B ficou travada por cerca de 24 segundos
(o tempo até a Sessão A dar `COMMIT`) e depois recebeu o erro de conflito. Só uma das duas
reservas foi gravada.

O prompt `reservas=!>` no fim da Sessão B indica que a transação dela falhou. Depois de um erro,
o PostgreSQL não aceita mais nenhum comando nessa transação até um `ROLLBACK`.

## Cenário 2: A desiste (ROLLBACK) e B consegue

Repetir os mesmos passos em outra data, mas no passo 5 a Sessão A faz `ROLLBACK;`.

| Passo | Sessão A | Sessão B |
|---|---|---|
| 1 | `BEGIN;` | |
| 2 | `SELECT criar_reserva(73, 1, '2026-12-23 14:00', '2026-12-23 16:00', 20);` → devolve o id. | |
| 3 | | `BEGIN;` |
| 4 | | `SELECT criar_reserva(95, 1, '2026-12-23 15:00', '2026-12-23 17:00', 15);` → **fica travado, esperando** |
| 5 | `ROLLBACK;` | |
| 6 | | destrava na hora e devolve o id da nova reserva. |
| 7 | | `COMMIT;` |

![alt text](images/4_concorrencia_terminalA.png)
![alt text](images/5_concorrencia_terminalB.png)

**Resultado:** a Sessão A chegou a receber o id 12444, mas desistiu com `ROLLBACK`, e essa reserva
deixou de existir. A Sessão B, que estava esperando, destravou e criou a reserva 12445. A reserva
de B só foi aceita porque a de A foi desfeita.

## Cenário 3: o mesmo usuário em duas salas ao mesmo tempo

Agora o conflito não é a sala, é a pessoa: o usuário 138 tenta reservar a sala 3 numa sessão e a
sala 4, no mesmo horário, na outra.

| Passo | Sessão A | Sessão B |
|---|---|---|
| 1 | `BEGIN;` | |
| 2 | `SELECT criar_reserva(138, 3, '2026-12-21 10:00', '2026-12-21 12:00', 10);` | |
| 3 | | `BEGIN;` |
| 4 | | `SELECT criar_reserva(138, 4, '2026-12-21 11:00', '2026-12-21 12:00', 10);` → **espera** |
| 5 | `COMMIT;` | |
| 6 | | `ERROR: Você já tem outra reserva nesse horário.` |
| 7 | | `ROLLBACK;` |

![alt text](images/6_concorrencia_terminalA.png)
![alt text](images/7_concorrencia_terminalB.png)

**Resultado:** a Sessão A criou a reserva 12446 na sala 3. A Sessão B esperou cerca de 15 segundos
e foi bloqueada, mesmo sendo outra sala, porque o usuário 138 já estava ocupado nesse horário.

A mensagem é diferente da do cenário 1 porque a `criar_reserva` usa `GET STACKED DIAGNOSTICS` para
descobrir qual constraint barrou a reserva (`usuario_sem_conflito` em vez de `sem_conflito`).

---

## Por que a Sessão B espera, em vez de falhar na hora?

Quando a Sessão A insere, a reserva dela ainda **não está confirmada**. Ao tentar inserir, a
Sessão B encontra essa reserva "pendente", que conflita com a dela, e ainda não tem como decidir:

- se A confirmar, existe conflito → B recebe erro (cenários 1 e 3);
- se A desistir, não existe conflito → B é aceita (cenário 2).

Então B **espera a transação de A terminar**. É assim que o PostgreSQL garante a consistência
sem nenhuma ajuda da aplicação.

Os tempos de espera nos prints (24 s, 1 min 37 s e 15 s) são o tempo que levamos para ir até a
Sessão A e digitar `COMMIT` ou `ROLLBACK`. A Sessão B espera o quanto for preciso.