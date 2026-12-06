# Consultas analíticas

O código das consultas está em [`sql/08_consultas_analiticas.sql`](../sql/08_consultas_analiticas.sql).

```bash
psql -U postgres -h localhost -d reservas -P pager=off -f sql/08_consultas_analiticas.sql
```

Os resultados abaixo são de uma execução com o seed de cerca de 12 mil reservas. Como as datas do
seed são relativas ao dia em que ele roda, outra execução pode dar números um pouco diferentes.

"Reserva efetiva" = status `ATIVA` ou `CONCLUIDA`. As canceladas não ocuparam a sala.

| # | Pergunta                                    | Técnicas                                        |
|---|---------------------------------------------|-------------------------------------------------|
| 1 | Quem usa o quê?                             | JOIN, GROUP BY, HAVING                          |
| 2 | Quem cancela acima da média?                | JOIN, GROUP BY, HAVING, subconsulta             |
| 3 | Como as horas reservadas evoluem mês a mês? | JOIN, CTE, window function `LAG`                |
| 4 | Quais as 3 salas mais usadas de cada mês?   | JOIN, CTE, window function `RANK`               |
| 5 | Como as reservas se distribuem na semana?   | subconsulta no FROM, window function `SUM OVER` |

---

## Consulta 1: quem usa o quê

**Pergunta:** quantas reservas efetivas cada tipo de usuário fez em cada tipo de sala, e quão
cheias as salas ficaram em média? Só as combinações com mais de 300 reservas.

```text
 tipo_usuario |  tipo_sala  | reservas | media_pessoas | lotacao_media_pct
--------------+-------------+----------+---------------+-------------------
 ALUNO        | SALA        |     6439 |          30.9 |              66.1
 ALUNO        | LABORATORIO |     2742 |          20.4 |              66.0
 PROFESSOR    | SALA        |     1206 |          30.7 |              65.3
 PROFESSOR    | LABORATORIO |      498 |          21.2 |              67.6
 SERVIDOR     | SALA        |      376 |          30.7 |              66.5
(5 rows)
```

**Interpretação:** alunos fazem a grande maioria das reservas, o que é coerente com o seed, em que
80% dos usuários são alunos. A combinação servidor + laboratório não aparece porque teve 300
reservas ou menos e foi cortada pelo `HAVING`. A lotação média fica em torno de 66% em todos os
grupos.

---

## Consulta 2: quem cancela acima da média

**Pergunta:** quais usuários têm taxa de cancelamento maior que a taxa média do sistema todo?
(Só usuários com 20 reservas ou mais, para evitar taxas distorcidas por poucas reservas.)


```text
 id  |       nome        |   tipo    | total_reservas | canceladas | taxa_cancelamento_pct
-----+-------------------+-----------+----------------+------------+-----------------------
  16 | Eduarda Araújo    | ALUNO     |             40 |          8 |                  20.0
 242 | Samuel Oliveira   | PROFESSOR |             41 |          8 |                  19.5
 245 | Olívia Medeiros   | PROFESSOR |             42 |          8 |                  19.0
 139 | João Lima         | ALUNO     |             42 |          8 |                  19.0
 214 | Hugo Nóbrega      | ALUNO     |             42 |          8 |                  19.0
 286 | Rafaela Araújo    | SERVIDOR  |             42 |          7 |                  17.5
  39 | Gabriela Oliveira | ALUNO     |             40 |          7 |                  17.5
 114 | Carla Araújo      | ALUNO     |             42 |          7 |                  16.7
 263 | Samuel Araújo     | PROFESSOR |             42 |          7 |                  16.7
 151 | Bruno Almeida     | ALUNO     |             42 |          7 |                  16.7
(10 rows)
```

**Interpretação:** os 10 usuários que mais cancelam têm entre 16,7% e 20% de cancelamentos.

---

## Consulta 3: evolução mensal das horas reservadas

**Pergunta:** quantas horas foram reservadas por mês em salas e em laboratórios, e quanto isso
mudou em relação ao mês anterior?


```text
    tipo     |   mes   | horas | variacao_mes_anterior
-------------+---------+-------+-----------------------
 SALA        | 2026-06 |  1766 |
 SALA        | 2026-07 |  2096 |                   330
 SALA        | 2026-08 |  1917 |                  -179
 SALA        | 2026-09 |  1939 |                    22
 SALA        | 2026-10 |  2003 |                    64
 SALA        | 2026-11 |  1872 |                  -131
 SALA        | 2026-12 |   462 |                 -1410
 LABORATORIO | 2026-06 |   700 |
 LABORATORIO | 2026-07 |   848 |                   148
 LABORATORIO | 2026-08 |   831 |                   -17
 LABORATORIO | 2026-09 |   876 |                    45
 LABORATORIO | 2026-10 |   886 |                    10
 LABORATORIO | 2026-11 |   830 |                   -56
 LABORATORIO | 2026-12 |   182 |                  -648
(14 rows)
```

**Interpretação:**
- O primeiro mês de cada tipo não tem variação, porque não existe mês anterior. O `LAG` devolve `NULL`.
- Junho e dezembro estão incompletos: o seed cobre os últimos 180 dias e os próximos 14. Por
  isso a queda grande em dezembro (−1410 e −648) não significa menos uso, só menos dias no período.
- Nos meses completos, as salas ficam em torno de 1.900 a 2.100 horas e os laboratórios em torno
  de 830 a 890 horas. Há mais salas (14) do que laboratórios (6).

---

## Consulta 4: as 3 salas mais usadas de cada mês

**Pergunta:** em cada mês, quais foram as 3 salas com mais horas reservadas?


```text
   mes   | posicao |      sala      | horas
---------+---------+----------------+-------
 2026-06 |       1 | Sala 105       |   144
 2026-06 |       2 | Sala 202       |   139
 2026-06 |       3 | Sala 205       |   137
 2026-07 |       1 | Sala 203       |   166
 2026-07 |       2 | Sala 205       |   164
 2026-07 |       3 | Sala 101       |   157
 2026-08 |       1 | Laboratório 02 |   149
 2026-08 |       1 | Sala 101       |   149
 2026-08 |       3 | Sala 205       |   147
 2026-09 |       1 | Laboratório 05 |   161
 2026-09 |       2 | Laboratório 03 |   155
 2026-09 |       2 | Laboratório 02 |   155
 2026-10 |       1 | Sala 205       |   160
 2026-10 |       2 | Sala 104       |   158
 2026-10 |       3 | Laboratório 02 |   156
 2026-11 |       1 | Laboratório 02 |   161
 2026-11 |       2 | Laboratório 06 |   153
 2026-11 |       3 | Sala 104       |   148
 2026-12 |       1 | Sala 204       |    42
 2026-12 |       2 | Laboratório 04 |    41
 2026-12 |       3 | Sala 103       |    40
 2026-12 |       3 | Sala 201       |    40
 2026-12 |       3 | Sala 107       |    40
(23 rows)
```

**Interpretação: o resultado mostra como o `RANK` trata empates.**
- **Agosto:** Laboratório 02 e Sala 101 empataram com 149 h, e os dois ficaram em 1º. A
  próxima sala ficou em 3º, não em 2º: o `RANK` pula a posição depois de um empate. Com
  `DENSE_RANK`, ela seria 2º; com `ROW_NUMBER`, não haveria empate (1, 2, 3).
- **Setembro:** empate no 2º lugar (Laboratório 03 e Laboratório 02, com 155 h).
- **Dezembro:** três salas empataram no 3º lugar e todas aparecem. Por isso são 23 linhas, e
  não 21 (7 meses × 3).

---

## Consulta 5: movimento por dia da semana

**Pergunta:** em que dias da semana acontecem as reservas, que percentual do total cada dia
representa e qual é o percentual acumulado?


```text
 dia_semana | reservas | pct_do_total | pct_acumulado
------------+----------+--------------+---------------
 Segunda    |     2137 |         18.7 |          18.7
 Terça      |     2030 |         17.7 |          36.4
 Quarta     |     2005 |         17.5 |          53.9
 Quinta     |     2096 |         18.3 |          72.2
 Sexta      |     2109 |         18.4 |          90.6
 Sábado     |      552 |          4.8 |          95.4
 Domingo    |      525 |          4.6 |         100.0
(7 rows)
```

**Interpretação:** de segunda a sexta, cada dia tem entre 17% e 19% das reservas, e juntos somam
mais de 90% do total. Sábado e domingo têm menos de 5% cada. O acumulado chega a 100% no
domingo, o que confere a conta.