-- PCT-15 (adiado): frete e comissão de compras antigas nasceram sem fornecedor (só o nome na descrição).
-- Liga cada conta ao parceiro de mesmo nome (cadastra como fornecedor se não existir). CPF/CNPJ completa-se no cadastro.
-- Só mexe em contas_pagar sem fornecedor_id, com a descrição gerada pela compra ("... - Frete FOB (nome)" / "... - Comissão do corretor (nome)").
-- Idempotente: depois de rodar, não sobra conta nessa situação.
DO $m$
DECLARE
    r record;
    v_nome text;
    v_pid uuid;
BEGIN
    FOR r IN
        SELECT cp.id, cp.tenant_id, cp.descricao
          FROM public.contas_pagar cp
         WHERE cp.fornecedor_id IS NULL
           AND (cp.descricao LIKE '% - Frete FOB (%)' OR cp.descricao LIKE '% - Comissão do corretor (%)')
    LOOP
        v_nome := btrim(substring(r.descricao FROM '\(([^()]*)\)$'));
        IF v_nome IS NULL OR v_nome = '' THEN
            CONTINUE;
        END IF;
        SELECT p.id INTO v_pid
          FROM public.parceiros p
         WHERE p.tenant_id = r.tenant_id AND lower(btrim(p.nome)) = lower(v_nome)
         ORDER BY p.created_at, p.id
         LIMIT 1;
        IF v_pid IS NULL THEN
            INSERT INTO public.parceiros (tenant_id, nome, is_supplier, status)
            VALUES (r.tenant_id, v_nome, true, 'ATIVO')
            RETURNING id INTO v_pid;
        END IF;
        UPDATE public.contas_pagar SET fornecedor_id = v_pid WHERE id = r.id;
    END LOOP;
END
$m$;
