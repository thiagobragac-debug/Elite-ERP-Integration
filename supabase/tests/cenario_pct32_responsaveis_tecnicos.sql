-- PCT-32 SAN-12/REP-21: responsáveis técnicos e revisão do modelo. Rodar SEMPRE dentro de BEGIN ... ROLLBACK (termina em RAISE).
DO $cenario$
DECLARE
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c'; v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_tpl uuid; v_r uuid; v_n int; v_res text := '';
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  SELECT id INTO v_tpl FROM protocolo_templates WHERE is_sistema AND nome = 'J-Synch' LIMIT 1;
  BEGIN PERFORM protocolo_template_revisar(v_tpl, gen_random_uuid()); v_res := v_res || 'FALHA revisou sem responsável' || E'\n';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || CASE WHEN SQLERRM LIKE '%Cadastre um responsável%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END || ' sem responsável cadastrado não destrava' || E'\n'; END;
  v_r := responsavel_tecnico_salvar(NULL, 'ZZ32 Dra Veterinária', 'CRMV-SP 00000', true);
  PERFORM protocolo_template_revisar(v_tpl, v_r);
  SELECT count(*) INTO v_n FROM protocolo_template_revisoes WHERE tenant_id = v_t AND template_id = v_tpl;
  v_res := v_res || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END || ' com responsável a revisão é registrada' || E'\n';
  v_res := v_res || CASE WHEN (SELECT revisao_tecnica FROM protocolo_templates WHERE id = v_tpl) THEN 'OK' ELSE 'FALHA' END || ' o modelo global continua marcado (conteúdo intocado)' || E'\n';
  BEGIN PERFORM protocolo_template_revisar((SELECT id FROM protocolo_templates WHERE NOT revisao_tecnica LIMIT 1), v_r); v_res := v_res || 'FALHA revisou modelo sem revisão pendente' || E'\n';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || 'OK modelo sem revisão pendente é recusado' || E'\n'; END;
  v_res := v_res || CASE WHEN has_function_privilege('anon', 'public.responsavel_tecnico_salvar(uuid,text,text,boolean)', 'EXECUTE') THEN 'FALHA' ELSE 'OK' END || ' anon não executa' || E'\n';
  RAISE EXCEPTION E'RESULTADO (rollback)\n%', v_res;
END
$cenario$;
