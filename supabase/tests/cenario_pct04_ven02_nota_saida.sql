-- PCT-04 / VEN-02: nota de saída com perfil só de Vendas (sem Financeiro). Rodar depois do _pct04_preambulo.sql.
DO $prep$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_qa uuid := 'ad7620c4-5f53-470f-8fc7-a9becd1f5fe9';
BEGIN
  PERFORM zz04_perfil('["all"]'::jsonb);
  PERFORM zz04_adm(format($q$INSERT INTO parceiros (id, tenant_id, nome, is_customer, status) VALUES ('00000000-0000-4000-8000-0000000000f1', %L, 'ZZ04 Cliente', true, 'ATIVO')$q$, v_t));
  PERFORM zz04_adm(format($q$INSERT INTO parceiros (id, tenant_id, nome, is_customer, status) VALUES ('00000000-0000-4000-8000-0000000000f2', %L, 'ZZ04 Cliente de outra empresa', true, 'ATIVO')$q$, v_qa));
  PERFORM zz04_adm(format($q$INSERT INTO romaneios (id, tenant_id, fazenda_id, codigo, comprador, destino, gta_numero, animais_qtd) VALUES ('00000000-0000-4000-8000-0000000000f3', %L, %L, 'ZZ04-ROM', 'ZZ04', 'ABATE', 'GTA-ZZ04', 2)$q$, v_t, v_f));
  -- título do acerto do romaneio (nasce no acerto, sem nota)
  PERFORM zz04_adm(format($q$INSERT INTO contas_receber (tenant_id, fazenda_id, cliente_id, descricao, romaneio_id, valor_total, data_vencimento, status)
      VALUES (%L, %L, '00000000-0000-4000-8000-0000000000f1', 'ZZ04 acerto', '00000000-0000-4000-8000-0000000000f3', 5000, current_date + 10, 'PENDENTE')$q$, v_t, v_f));
END $prep$;

DO $caso$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_nota uuid;
  v_nota_rom uuid;
  v_reg text := format($q$SELECT registrar_nota_saida(jsonb_build_object('tenant_id','%s','fazenda_id','%s','cliente_id','00000000-0000-4000-8000-0000000000f1','numero_nota','ZZ04-1','serie','1','natureza_operacao','Venda','data_emissao',current_date,'valor_total',1000,'modelo_fiscal','55','status','authorized'),
        '[]'::jsonb, jsonb_build_array(jsonb_build_object('valor_total',600,'data_vencimento',current_date + 30,'descricao','Parcela 1','metodo_recebimento','Boleto'), jsonb_build_object('valor_total',400,'data_vencimento',current_date + 60,'descricao','Parcela 2','metodo_recebimento','Boleto')))$q$, v_t, v_f);
BEGIN
  ---------------------------------------------- Vendas sem Financeiro
  PERFORM zz04_perfil('{"comercial":["read","write"]}');
  PERFORM zz04_espera('VEN-02 perfil só de Vendas: registra nota a prazo', v_reg, true);
  SELECT id INTO v_nota FROM notas_saida WHERE tenant_id = v_t AND numero_nota = 'ZZ04-1' LIMIT 1;
  PERFORM zz04_espera_adm('VEN-02: os 2 títulos a receber nasceram, ligados à nota',
     format($q$SELECT count(*) FROM contas_receber WHERE nota_saida_id = '%s' AND status = 'PENDENTE'$q$, v_nota), 2);
  PERFORM zz04_espera('VEN-02 perfil só de Vendas: cancela a nota',
     format($q$SELECT cancelar_nota_saida('%s', 'cancelamento de teste ZZ04')$q$, v_nota), true);
  PERFORM zz04_espera_adm('VEN-02: os títulos viraram CANCELADO',
     format($q$SELECT count(*) FROM contas_receber WHERE nota_saida_id = '%s' AND status = 'CANCELADO'$q$, v_nota), 2);
  PERFORM zz04_espera_adm('VEN-02: nenhum título da nota segue pendente',
     format($q$SELECT count(*) FROM contas_receber WHERE nota_saida_id = '%s' AND status = 'PENDENTE'$q$, v_nota), 0);

  -- nota de romaneio: o título do acerto passa a apontar para a nota (antes: zero linhas, sem erro)
  PERFORM zz04_espera('VEN-02 perfil só de Vendas: registra nota de romaneio',
     format($q$SELECT registrar_nota_saida(jsonb_build_object('tenant_id','%s','fazenda_id','%s','cliente_id','00000000-0000-4000-8000-0000000000f1','numero_nota','ZZ04-ROM','serie','1','natureza_operacao','Venda de animais','data_emissao',current_date,'valor_total',5000,'modelo_fiscal','55','status','authorized','romaneio_id','00000000-0000-4000-8000-0000000000f3'),
        '[]'::jsonb, '[]'::jsonb)$q$, v_t, v_f), true);
  SELECT id INTO v_nota_rom FROM notas_saida WHERE tenant_id = v_t AND numero_nota = 'ZZ04-ROM' LIMIT 1;
  PERFORM zz04_espera_adm('VEN-02: o título do romaneio ficou ligado à nota',
     format($q$SELECT count(*) FROM contas_receber WHERE romaneio_id = '00000000-0000-4000-8000-0000000000f3' AND nota_saida_id = '%s'$q$, v_nota_rom), 1);

  ---------------------------------------------- só leitura de Vendas
  PERFORM zz04_perfil('{"comercial":["read"]}');
  PERFORM zz04_espera('VEN-02 só leitura: não registra nota', replace(v_reg, 'ZZ04-1', 'ZZ04-2'), false, 'registrar notas de saída');
  PERFORM zz04_espera('VEN-02 só leitura: não cancela nota',
     format($q$SELECT cancelar_nota_saida('%s', 'tentativa sem permissao')$q$, v_nota_rom), false, 'cancelar notas de saída');

  ---------------------------------------------- sem Vendas
  PERFORM zz04_perfil('{"financeiro":["read","write"]}');
  PERFORM zz04_espera('VEN-02 perfil de Financeiro sem Vendas: não registra nota', replace(v_reg, 'ZZ04-1', 'ZZ04-3'), false, 'registrar notas de saída');

  ---------------------------------------------- cliente de outra empresa
  PERFORM zz04_perfil('{"comercial":["read","write"]}');
  PERFORM zz04_espera('VEN-02: cliente de outra empresa é recusado', replace(replace(v_reg, 'ZZ04-1', 'ZZ04-4'), '0000000000f1', '0000000000f2'), false, 'Cliente inválido');

  PERFORM zz04_fim();
END $caso$;
