-- Etapa 7 das criações, acertos depois do teste pela tela.
--   1. Desfazer um lançamento do Haras passa a conferir o módulo, como gravar já confere.
--   2. Desmama: a mãe ligada pelo cadastro (mae_id) vale antes do brinco digitado.
--   3. Parto de égua: o nome dado à cria entra como nome, e identifica o animal enquanto ele não tem marca.
--   4. A conta da comissão mostrava "2.00%".
-- Só troca trechos: cada função confere a definição viva e que o trecho aparece uma única vez.
-- Cenário: supabase/tests/cenario_especies_etapa7_acertos.sql
do $guarda$
declare
  v_modulo constant text := $t$  if not public.haras_modulo_ativo() then
    raise exception 'O módulo Haras não está contratado.';
  end if;
$t$;
  v_r record;
  v_def text;
begin
  for v_r in select * from (values
    ('public.haras_controle_excluir(uuid)', '0d553e47ed73aa7619f14e11cf7dd998', 1,
     '  select * into v_c from public.eguas_controles c where', v_modulo || '  select * into v_c from public.eguas_controles c where'),
    ('public.haras_embriao_acao(uuid,text)', '020a4ae7b6f5bad64eb09cc29466897f', 1,
     E'  if p_acao = ''excluir_coleta'' then\n    select k.fazenda_id', v_modulo || E'  if p_acao = ''excluir_coleta'' then\n    select k.fazenda_id'),
    ('public.haras_registro_desfazer(uuid)', '27c344577800713451e52d575a743151', 1,
     '  update registro_envios set deleted_at', v_modulo || '  update registro_envios set deleted_at'),
    ('public.haras_foto_principal(uuid)', 'f37489b0e031ef0e77c454da2543118d', 1,
     '  select x.animal_id, a.fazenda_id into', v_modulo || '  select x.animal_id, a.fazenda_id into'),

    ('public.registrar_desmama(uuid,uuid,date,jsonb,uuid,boolean)', '1855ad9dbeee9a992b284eb48405a817', 1,
     'data_nascimento, mae_brinco, parto_evento_id,', 'data_nascimento, mae_brinco, mae_id, parto_evento_id,'),
    ('public.registrar_desmama(uuid,uuid,date,jsonb,uuid,boolean)', null, 2,
     '-- Mãe: pelo parto que gerou a cria; sem ele, pelo brinco informado no cadastro.',
     '-- Mãe: pelo parto que gerou a cria (na transferência de embrião é a receptora); sem ele, pela mãe ligada no cadastro; por último, pelo brinco digitado.'),
    ('public.registrar_desmama(uuid,uuid,date,jsonb,uuid,boolean)', null, 3,
     '        IF v_mae IS NULL AND NULLIF(btrim(COALESCE(v_a.mae_brinco, '''')), '''') IS NOT NULL THEN',
     E'        IF v_mae IS NULL AND v_a.mae_id IS NOT NULL THEN\n            SELECT m.id INTO v_mae FROM animais m WHERE m.id = v_a.mae_id AND m.tenant_id = p_tenant_id AND m.deleted_at IS NULL AND m.id <> v_a.id;\n        END IF;\n        IF v_mae IS NULL AND NULLIF(btrim(COALESCE(v_a.mae_brinco, '''')), '''') IS NOT NULL THEN'),

    ('public.reproducao_criar_cria(uuid,uuid,jsonb,text)', 'a50a0530a568ec8065ead92147c0716d', 1,
     E'    v_mae_id   uuid;\nBEGIN', E'    v_mae_id   uuid;\n    v_nome     text;\nBEGIN'),
    ('public.reproducao_criar_cria(uuid,uuid,jsonb,text)', null, 2,
     E'    IF v_brinco IS NULL THEN\n',
     E'    -- Cavalo é conhecido pelo nome; em maiúsculas ele também é a identificação, como no cadastro do animal.\n    IF v_mae.especie_id = ''equino'' AND v_brinco IS NOT NULL THEN\n        v_nome := v_brinco;\n        v_brinco := upper(v_brinco);\n    END IF;\n\n    IF v_brinco IS NULL THEN\n'),
    ('public.reproducao_criar_cria(uuid,uuid,jsonb,text)', null, 3,
     E'        RAISE EXCEPTION ''O brinco % já está em uso por outro animal. Informe outro brinco para a cria.'', v_brinco;\n',
     E'        IF v_nome IS NOT NULL THEN\n            RAISE EXCEPTION ''Já existe um animal com o nome ou a marca %. Informe outro nome para a cria.'', v_nome;\n        END IF;\n        RAISE EXCEPTION ''O brinco % já está em uso por outro animal. Informe outro brinco para a cria.'', v_brinco;\n'),
    ('public.reproducao_criar_cria(uuid,uuid,jsonb,text)', null, 4,
     'tenant_id, fazenda_id, brinco, sexo, raca, categoria, status, data_nascimento,', 'tenant_id, fazenda_id, brinco, nome, sexo, raca, categoria, status, data_nascimento,'),
    ('public.reproducao_criar_cria(uuid,uuid,jsonb,text)', null, 5,
     'p_tenant_id, v_mae.fazenda_id, v_brinco, v_sexo, v_raca,', 'p_tenant_id, v_mae.fazenda_id, v_brinco, v_nome, v_sexo, v_raca,'),

    ('public.fn_romaneio_sync_comissao(uuid)', 'e3bfdaa0c4d5730ecd3eaf2f2f4d6680', 1,
     '''Comissão '' || r.comissao_percentual || ''% - Romaneio ''', '''Comissão '' || replace(trim_scale(r.comissao_percentual)::text, ''.'', '','') || ''% - Romaneio ''')
  ) t(funcao, md5_vivo, passo, de, para) order by funcao, passo loop
    v_def := pg_get_functiondef(v_r.funcao::regprocedure);
    if v_r.passo = 1 and md5(v_def) <> v_r.md5_vivo then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', v_r.funcao;
    end if;
    if (length(v_def) - length(replace(v_def, v_r.de, ''))) <> length(v_r.de) then
      raise exception 'o trecho % não aparece uma única vez em %', v_r.passo, v_r.funcao;
    end if;
    execute replace(v_def, v_r.de, v_r.para);
  end loop;
end
$guarda$;
