# Índices e EXPLAIN ANALYZE

## 1. Objetivo e método

O objetivo foi medir o efeito de dois índices em consultas que a aplicação
realmente faz: as reservas de um usuário (`v_reservas_usuario`) e a agenda de
uma sala em um dia (`v_agenda_dia`).

Para cada consulta rodamos `EXPLAIN (ANALYZE, BUFFERS)` antes e depois de
criar o índice. Cada plano foi executado duas vezes, a primeira serve só para
aquecer o cache e é descartada e a segunda é a que usamos. Os parâmetros
foram escolhidos a partir dos dados, para que as consultas nunca
voltassem vazias. Tudo roda em um único script (`sql/99_explain.sql`) e a saída
completa está em `docs/resultado_explain.txt`.

## 2. Ambiente

| Item | Valor |
|---|---|
| SGBD | PostgreSQL 19 |
| Reservas na tabela | 12 484 |
| Tamanho da tabela `reserva` | 1032 kB (129 páginas de 8 kB) |
| Usuários / salas | 300 / 20 |

Índices que já existiam, criados pelas constraints:

| Índice | Tipo | Tamanho |
|---|---|---|
| `reserva_pkey` | btree em `(id)` | 288 kB |
| `sem_conflito` | GiST em `(sala_id, periodo)` parcial: `WHERE status = 'ATIVA'` | 40 kB |
| `usuario_sem_conflito` | GiST em `(usuario_id, periodo)` parcial: `WHERE status = 'ATIVA'` | 40 kB |

![Índices antes](images/8_explain_indices_antes.png)

Por serem parciais, os dois índices GiST só podem ser usados por consultas que
filtrem `status = 'ATIVA'`. As duas consultas analisadas incluem reservas de
outros status, então não conseguem usá-los. No PostgreSQL, uma chave estrangeira
também não cria índice automaticamente. Por isso, antes dos nossos índices, nada
atendia a filtros por `usuario_id` ou por sala e dia.

---

## 3. Índice 1: `idx_reserva_usuario`

```sql
CREATE INDEX idx_reserva_usuario ON reserva (usuario_id);
```

**Consulta** (usuário 4, que tem 42 reservas, cerca de 0,3% da tabela):

```sql
SELECT reserva_id, sala, dia, inicio, fim, status
FROM v_reservas_usuario
WHERE usuario_id = 4;
```

**Por que escolhemos:** a `v_reservas_usuario` mostra reservas de todos os
status, então o GiST parcial não se aplica. É a consulta típica de "minhas
reservas".

| | Antes | Depois |
|---|---|---|
| Varredura em `reserva` | `Seq Scan` | `Bitmap Heap Scan` + `Bitmap Index Scan` em `idx_reserva_usuario` |
| Linhas descartadas pelo filtro | 12 442 | 0 |
| Páginas lidas em `reserva` | 129 | 44 (42 da tabela + 2 do índice) |
| `Buffers` do plano inteiro | 130 | 45 |
| Custo estimado | 287,58 | 96,22 |
| `Execution Time` | 0,837 ms | 0,200 ms |

![Consulta 1 antes](images/9_explain_c1_antes.png)

![Consulta 1 depois](images/10_explain_c1_depois.png)

**Análise:** sem índice, o PostgreSQL leu as 129 páginas da tabela e descartou
12 442 das 12 484 linhas para devolver só 42. Com o índice, ele consultou o
`Bitmap Index Scan` (2 páginas) para saber onde estavam as 42 linhas e visitou só
as páginas necessárias. As leituras de `reserva` caíram cerca de 66%, e o tempo
foi 4,2 vezes menor.

O ganho é moderado porque `Heap Blocks: exact=42` mostra que as 42 reservas do
usuário estão em 42 páginas diferentes. O seed inseriu as reservas em ordem de
data, então as de um mesmo usuário ficam espalhadas pela tabela, e o índice
ajuda a achá-las, mas não evita visitar cada página. O plano usou `Bitmap` em vez
de `Index Scan` simples por esse motivo: com várias linhas espalhadas, é mais
eficiente juntar os endereços primeiro e visitar cada página uma única vez.

---

## 4. Índice 2: `idx_reserva_sala_dia`

```sql
CREATE INDEX idx_reserva_sala_dia
  ON reserva (sala_id, ((lower(periodo) AT TIME ZONE 'America/Fortaleza')::date));
```

**Consulta** (sala 11, dia 03/09/2026):

```sql
SELECT reserva_id, inicio, fim, responsavel, qtd_pessoas, status
FROM v_agenda_dia
WHERE sala_id = 11 AND dia = '2026-09-03';
```

**Por que escolhemos:** a agenda mostra reservas `ATIVA` e `CONCLUIDA`, então o
GiST parcial não serve. Além disso, o dia não é uma coluna: é uma expressão
sobre `lower(periodo)`, que um índice comum em `periodo` não atende. Por isso o
índice é de **expressão**, com exatamente a mesma conversão de fuso e o mesmo
`::date` da view.

| | Antes | Depois |
|---|---|---|
| Varredura em `reserva` | `Seq Scan` | `Bitmap Heap Scan` + `Bitmap Index Scan` em `idx_reserva_sala_dia` |
| Linhas descartadas pelo filtro | 12 480 | 1 |
| Páginas lidas em `reserva` | 129 | 3 (1 da tabela + 2 do índice) |
| `Buffers` do plano inteiro | 133 | 7 |
| Custo estimado | 452,18 | 20,45 |
| `Execution Time` | 1,940 ms | 0,133 ms |

![Consulta 2 antes](images/11_explain_c2_antes.png)

![Consulta 2 depois](images/12_explain_c2_depois.png)

**Análise:** sem índice, o PostgreSQL leu a tabela inteira (129 páginas) e
avaliou o filtro de status, sala e dia linha a linha, descartando 12 480 linhas
para devolver 4. Com o índice, uma única busca em `(sala_id, dia)` encontrou 5
linhas em 1 página da tabela. O `Recheck Cond` do plano mostra a expressão
idêntica à da view, e foi isso que permitiu ao planner reconhecer o índice. O
tempo caiu 14,6 vezes e as páginas lidas em `reserva` caíram cerca de 98%.

O índice não é parcial, então ele encontra reservas de qualquer status, e o filtro
`status = ANY ('{ATIVA,CONCLUIDA}')` ainda descartou 1 linha (uma reserva
cancelada). O plano também mudou de forma, com outra ordem de junção, mas o
ponto central é o nó que lê `reserva`. As varreduras que sobraram em `sala` (20
linhas) e `usuario` (300 linhas) são baratas (1 e 3 páginas), e o planner as
mantém corretamente, porque para tabelas tão pequenas ler tudo custa menos do
que usar índice.

---

## 5. Custo dos índices

![Tamanho dos índices](images/14_explain_tamanho_indices.png)

| Índice | Tamanho | % da tabela (1032 kB) |
|---|---|---|
| `idx_reserva_usuario` | 112 kB | 10,9% |
| `idx_reserva_sala_dia` | 184 kB | 17,8% |
| Total dos dois | 296 kB | 28,7% |

![Índices depois](images/13_explain_indices_depois.png)

Um índice custa espaço e trabalho a cada escrita: depois da criação, cada
`INSERT` ou `UPDATE` que mude as colunas indexadas passa a atualizar cinco
índices em vez de três. **Não medimos** o impacto nas escritas neste trabalho.
Consideramos que o custo vale a pena porque as consultas de agenda e de reservas
do usuário são as que o sistema mais executa, enquanto reservas novas são
criadas com muito menos frequência.

## 6. Conclusão

O planner só usa um índice quando ele corresponde ao filtro da consulta e
descarta muitas linhas: aqui, 0,3% e 0,03% da tabela. Os índices criados pelo
`EXCLUDE` não ajudaram nas consultas analisadas porque são parciais, e a
expressão do índice 2 teve de ser idêntica à da view para ser usada.

Com 12 mil linhas, os tempos são de frações de milissegundo e todo o dado está em
cache, então a diferença em milissegundos é pequena e varia de uma execução para
outra. O que não varia, e mostra o efeito real, são as páginas lidas e as linhas
descartadas. Em uma tabela com milhões de reservas, o `Seq Scan` cresceria na
mesma proporção da tabela, enquanto a busca pelo índice cresceria muito pouco, e
é nesse cenário que os índices fariam diferença grande.

## 7. Como reproduzir

```powershell
# A partir da raiz do projeto, com o banco recriado e populado (00 a 06):
cmd /c "psql -U postgres -h localhost -d reservas -v ON_ERROR_STOP=1 -f sql/99_explain.sql > docs\resultado_explain.txt 2>&1"
```

O script remove os índices, mede o "antes", executa `sql/07_indices.sql` e mede o
"depois".