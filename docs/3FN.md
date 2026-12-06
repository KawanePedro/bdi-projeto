# Justificativa 3FN

## Visão geral

| Tabela | Chave primária | Outras chaves candidatas | Atributos não-chave |
|---|---|---|---|
| `usuario` | `id` | `email` | `nome`, `tipo` |
| `sala` | `id` | `nome` | `tipo`, `capacidade`, `localizacao` |
| `recurso` | `id` | `nome` | `descricao` |
| `sala_recurso` | (`sala_id`, `recurso_id`) | nenhuma | `quantidade` |
| `reserva` | `id` | nenhuma | `usuario_id`, `sala_id`, `periodo`, `qtd_pessoas`, `status`, `criada_em` |
| `log_reserva` | `id` | nenhuma | `reserva_id`, `operacao`, `dados_antigos`, `dados_novos`, `usuario_db`, `ocorrido_em` |

## Primeira forma normal (1FN)

Todos os atributos guardam valores atômicos, sem grupos repetidos.

- Uma sala pode ter vários recursos, e isso seria um atributo
  multivalorado. Em vez de guardar uma lista dentro de `sala` (por exemplo,
  "Projetor, Quadro branco"), a relação foi para a tabela associativa
  `sala_recurso`, com uma linha por par.
  
- `periodo` guarda início e fim como um único valor do tipo intervalo
  (`tstzrange`), tratado sempre como uma unidade. O PostgreSQL manipula o
  intervalo diretamente, e o
  `EXCLUDE` depende disso.

## Segunda forma normal (2FN)

Está na 1FN e nenhum atributo não-chave depende só de parte da chave.

Só a `sala_recurso` tem chave composta. Seu único atributo não-chave,
`quantidade`, depende do par completo (a quantidade de projetores da sala 5 não
é determinada só pela sala 5 nem só pelo projetor, mas pelo os dois).
Todas as outras tabelas tem chave de uma coluna (`id`), e nelas a 2FN é
automática.

## Terceira forma normal (3FN)

Está na 2FN e nenhum atributo não-chave depende de outro atributo não-chave.
(dependência transitiva). Dependências funcionais (DF) de cada tabela:

| Tabela | Dependências funcionais | Conclusão |
|---|---|---|
| `usuario` | `id -> nome, email, tipo` e `email -> id, nome, tipo` | Só chaves candidatas determinam atributos |
| `sala` | `id -> nome, tipo, capacidade, localizacao` e `nome -> id, tipo, capacidade, localizacao` | Não existe `tipo -> capacidade` nem `localizacao -> capacidade` |
| `recurso` | `id -> nome, descricao` e `nome -> id, descricao` | Ok |
| `sala_recurso` | `(sala_id, recurso_id) -> quantidade` | Um único atributo não-chave, que depende de toda a chave |
| `reserva` | `id -> usuario_id, sala_id, periodo, qtd_pessoas, status, criada_em` | Só a chave determina os demais atributos |
| `log_reserva` | `id -> reserva_id, operacao, dados_antigos, dados_novos, usuario_db, ocorrido_em` | Ok |

## A dependência transitiva

Se `reserva` tivesse, por exemplo, uma coluna `capacidade_sala`, teríamos:
```
id  →  sala_id  →  capacidade_sala
```
Um atributo não-chave  dependeria de outro não-chave, o que é uma dependência transitiva e viola a 3FN. Na prática,
trocar a capacidade de uma sala exigiria atualizar todas as suas reservas, e uma
atualização esquecida deixaria o banco inconsistente. Do jeito atual, a capacidade
existe em **um único lugar** (`sala.capacidade`) e é consultada por `JOIN` ou pelo
trigger de validação.