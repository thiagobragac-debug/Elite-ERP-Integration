-- PCT-04e: numeração de documentos de venda só para quem escreve em Vendas. Rodar depois do _pct04_preambulo.sql.
DO $caso$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
BEGIN
  PERFORM zz04_perfil('{"financeiro":["read","write"]}');
  PERFORM zz04_espera('NUM perfil sem Vendas: não gera numeração', format($q$SELECT proximo_numero_documento('%s', 'pedido_venda')$q$, v_t), false, 'numeração');
  PERFORM zz04_perfil('{"comercial":["read"]}');
  PERFORM zz04_espera('NUM Vendas só leitura: não gera numeração', format($q$SELECT proximo_numero_documento('%s', 'nota_saida')$q$, v_t), false, 'numeração');
  PERFORM zz04_perfil('{"comercial_pedidos":["read","write"]}');
  PERFORM zz04_espera('NUM Vendas (chave de tela) escreve: gera numeração', format($q$SELECT proximo_numero_documento('%s', 'pedido_venda')$q$, v_t), true);
  PERFORM zz04_perfil('{"comercial":["read","write"]}');
  PERFORM zz04_espera('NUM Vendas escreve: gera numeração da nota', format($q$SELECT proximo_numero_documento('%s', 'nota_saida')$q$, v_t), true);
  PERFORM zz04_fim();
END $caso$;
