# Justificativa dos ON DELETE

## Resumo

| Chave estrangeira | Referencia | `ON DELETE` | Efeito |
|---|---|---|---|
| `reserva.usuario_id` | `usuario(id)` | `RESTRICT` | Não permite apagar um usuário que tenha reservas |
| `reserva.sala_id` | `sala(id)` | `RESTRICT` | Não permite apagar uma sala que tenha reservas |
| `sala_recurso.sala_id` | `sala(id)` | `CASCADE` | Ao apagar uma sala, seus vínculos com recursos são removidos junto |
| `sala_recurso.recurso_id` | `recurso(id)` | `RESTRICT` | Não permite apagar um recurso que esteja em alguma sala |
| `log_reserva.reserva_id` | nenhuma | sem FK | O log é independente da tabela `reserva` |


## POr que?

1. Dados com valor próprio ou histórico (usuários, salas, recursos,
   reservas): `RESTRICT`. Apagar um registro não deve apagar nem deixar orfão o
   que depende dele.
2. Linhas que só existem para ligar duas entidades (`sala_recurso`):
   `CASCADE`, porque sem uma das pontas elas não têm mais significado.
3. Tabela auditoria: sem chave estrangeira para ser modificada por qualquer
   alteração das outras tabelas.

## Justificativa de cada chave

### `reserva.usuario_id -> usuario` : `RESTRICT`

As reservas são o histórico de uso das salas. Os relatórios (`taxa_ocupacao`,
`mv_ocupacao_mensal`) e a agenda dependem delas. Com `CASCADE`, apagar um usuário
apagaria todas as suas reservas e mudaria os números dos meses passados. Com
`SET NULL`, a reserva ficaria sem dono, o que contradiz a participação
(1,1) no DER conceitual e o `NOT NULL` da coluna. O `RESTRICT` faz com que a gente tenha que
tratar essas reservas antes de qualquer remoção.

### `reserva.sala_id -> sala` : `RESTRICT`

Mesmo coisa: a sala é parte do histórico de cada reserva. `CASCADE` apagaria
o registro de uso, e `SET NULL` contraria o
`NOT NULL`.

### `sala_recurso.sala_id -> sala` : `CASCADE`

Uma linha de `sala_recurso` só afirma 'a sala X tem N unidades do recurso Y'.
Ela não tem valor próprio nem histórico. Sem a sala essa informação deixa de ter
sentido, e mantê-la deixaria uma linha orfã. Remover junto é seguro porque o
efeito é local e porque uma sala com reservas nem chega a ser apagada,
já que o `RESTRICT` de `reserva.sala_id` barra antes.
Na prática, só se apaga uma sala que nunca foi reservada, e nesse caso a limpeza
automática dos seus recursos é feita.

### `sala_recurso.recurso_id -> recurso` : `RESTRICT`

Aqui o efeito seria maior: um recurso que está em muitas
salas, um `CASCADE` removeria o inventário de todas elas com um único comando.
Com `RESTRICT`, o admin precisa antes 'retirar' as alocações. A diferença em relação a `sala`
é proposital: apagar uma sala afeta só as suas linhas, e apagar um recurso afeta
várias salas.

### `log_reserva.reserva_id` : sem FK

O log registra o que aconteceu e precisa continuar existindo mesmo que a reserva 
seja alterada ou removida. Sem FK, a coluna `reserva_id` é um identificador histórico, 
e o log é independente das tabelas de negócio.

## O cancelamento não usa DELETE

Cancelar uma reserva não apaga a linha: muda `status` para `CANCELADA`, por meio da function `cancelar_reserva`.

- o histórico se mantem, e os relatórios continuam corretos;
- o horário volta a ficar disponível, porque os dois `EXCLUDE` só olham reservas
  com `status = 'ATIVA'`.