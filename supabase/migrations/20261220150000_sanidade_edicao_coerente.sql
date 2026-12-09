-- PCT-10 · SAN-01 + VIVO-04 — Editar manejo sanitário sem desencontrar produto, estoque, custo e datas.
--
-- SAN-01: ao trocar o produto na edição, o nome ia para um produto e a baixa/carência ficavam no outro.
--   (a) manejo REALIZADO: o nome do produto passa a ser campo protegido (junto de produto_id e dose);
--   (b) manejo PENDENTE: ao trocar o produto, o servidor copia nome e carência do produto novo
--       (o estoque só é baixado na confirmação, que lê produto_id da linha).
-- VIVO-04: editar a data do manejo não movia sanidade_animais.data_aplicacao nem o reforço agendado
--   (D+N da data antiga). Agora a data dos animais acompanha e o reforço PENDENTE gerado pelo manejo é
--   reagendado; reforço já realizado não é mexido.
--
-- Decisão: data_manejo NÃO entra na lista de campos protegidos do manejo REALIZADO (o texto do SAN-01
-- sugeria incluir). O teste ao vivo (VIVO-04) e o pedido do pacote exigem poder corrigir a data de um
-- manejo realizado; o estoque/custo não dependem da data. Data futura em manejo realizado continua vedada.
-- Parte da definição VIVA de trg_sanidade_protege_realizado (09/12/2026).

CREATE OR REPLACE FUNCTION public.trg_sanidade_protege_realizado()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
    -- Só edição direta do usuário. Chamadas de dentro de outras funções (confirmar, excluir,
    -- estornar) rodam em profundidade maior e seguem livres.
    IF pg_trigger_depth() > 1 OR auth.uid() IS NULL THEN
        RETURN NEW;
    END IF;
    IF upper(coalesce(OLD.status, '')) = 'REALIZADO' AND OLD.deleted_at IS NULL AND NEW.deleted_at IS NULL THEN
        IF upper(coalesce(NEW.status, '')) IS DISTINCT FROM 'REALIZADO'
           OR NEW.animal_id IS DISTINCT FROM OLD.animal_id
           OR NEW.lote_id IS DISTINCT FROM OLD.lote_id
           OR NEW.produto_id IS DISTINCT FROM OLD.produto_id
           OR btrim(coalesce(NEW.produto, '')) IS DISTINCT FROM btrim(coalesce(OLD.produto, ''))
           OR btrim(coalesce(NEW.dose, '')) IS DISTINCT FROM btrim(coalesce(OLD.dose, '')) THEN
            RAISE EXCEPTION 'Manejo já realizado: não é possível trocar status, animal, lote, produto ou dose (o estoque e o custo já foram baixados). Exclua o manejo (o estoque é estornado) e lance de novo.'
                USING ERRCODE = 'P0001';
        END IF;
        -- Data futura num manejo realizado não faz sentido (a aplicação já aconteceu).
        IF NEW.data_manejo IS DISTINCT FROM OLD.data_manejo
           AND NEW.data_manejo > (now() AT TIME ZONE 'America/Sao_Paulo')::date THEN
            RAISE EXCEPTION 'Data futura não permitida para um manejo REALIZADO. Ajuste a data do manejo.'
                USING ERRCODE = 'P0001';
        END IF;
    END IF;
    RETURN NEW;
END;
$function$;

-- SAN-01 (b): manejo PENDENTE com produto trocado grava nome e carência do produto novo.
CREATE OR REPLACE FUNCTION public.trg_sanidade_pendente_produto_coerente()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_nome TEXT;
    v_abate INT;
    v_leite INT;
BEGIN
    IF upper(coalesce(OLD.status, '')) <> 'PENDENTE' OR NEW.deleted_at IS NOT NULL THEN
        RETURN NEW;
    END IF;
    IF NEW.produto_id IS NOT DISTINCT FROM OLD.produto_id
       AND btrim(coalesce(NEW.produto, '')) IS NOT DISTINCT FROM btrim(coalesce(OLD.produto, '')) THEN
        RETURN NEW;
    END IF;

    IF NEW.produto_id IS NULL THEN
        -- Digitou outro nome sem escolher da lista do estoque: sem o id a confirmação não baixaria o produto certo.
        IF OLD.produto_id IS NOT NULL AND btrim(coalesce(NEW.produto, '')) <> '' THEN
            RAISE EXCEPTION 'Selecione o produto na lista do estoque.' USING ERRCODE = 'P0001';
        END IF;
        RETURN NEW;
    END IF;

    SELECT nome,
           GREATEST(coalesce(carencia_abate_dias, 0), coalesce(carencia_dias, 0)),
           coalesce(carencia_leite_dias, 0)
      INTO v_nome, v_abate, v_leite
      FROM produtos
     WHERE id = NEW.produto_id AND tenant_id = NEW.tenant_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Produto não encontrado neste tenant.' USING ERRCODE = 'P0001';
    END IF;

    NEW.produto := v_nome;
    -- Produto trocado: carência é a do produto novo (a do antigo não vale mais).
    IF NEW.produto_id IS DISTINCT FROM OLD.produto_id THEN
        NEW.carencia_abate_dias := v_abate;
        NEW.carencia_dias := v_abate;
        NEW.carencia_leite_dias := v_leite;
    END IF;
    RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_03_sanidade_pendente_produto ON public.sanidade;
CREATE TRIGGER trg_03_sanidade_pendente_produto
    BEFORE UPDATE ON public.sanidade
    FOR EACH ROW EXECUTE FUNCTION public.trg_sanidade_pendente_produto_coerente();

-- VIVO-04: a data do manejo arrasta a data de aplicação dos animais e o reforço agendado.
-- O reforço é um manejo PENDENTE gravado pela tela com observacao
-- 'Reforço agendado (D+N) do manejo de dd/mm/aaaa' (mesmo animal/lote e mesmo produto).
CREATE OR REPLACE FUNCTION public.trg_sanidade_data_move_filhos()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_ref RECORD;
    v_m TEXT[];
    v_dias INT;
    v_antiga TEXT := to_char(OLD.data_manejo, 'DD/MM/YYYY');
    v_nova TEXT := to_char(NEW.data_manejo, 'DD/MM/YYYY');
BEGIN
    IF NEW.data_manejo IS NOT DISTINCT FROM OLD.data_manejo OR NEW.deleted_at IS NOT NULL THEN
        RETURN NEW;
    END IF;

    UPDATE sanidade_animais
       SET data_aplicacao = NEW.data_manejo
     WHERE sanidade_id = NEW.id AND tenant_id = NEW.tenant_id;

    FOR v_ref IN
        SELECT r.id, r.observacao
          FROM sanidade r
         WHERE r.tenant_id = NEW.tenant_id
           AND r.id <> NEW.id
           AND r.deleted_at IS NULL
           AND upper(coalesce(r.status, '')) = 'PENDENTE'
           AND r.produto_id IS NOT DISTINCT FROM NEW.produto_id
           AND r.animal_id IS NOT DISTINCT FROM NEW.animal_id
           AND r.lote_id IS NOT DISTINCT FROM NEW.lote_id
           AND r.observacao LIKE 'Reforço agendado (D+%) do manejo de ' || v_antiga
    LOOP
        v_m := regexp_match(v_ref.observacao, '^Reforço agendado \(D\+([0-9]+)\) do manejo de ');
        IF v_m IS NULL THEN
            CONTINUE;
        END IF;
        v_dias := v_m[1]::INT;
        UPDATE sanidade
           SET data_manejo = NEW.data_manejo + v_dias,
               observacao = 'Reforço agendado (D+' || v_dias || ') do manejo de ' || v_nova,
               updated_at = now()
         WHERE id = v_ref.id AND tenant_id = NEW.tenant_id;
    END LOOP;
    RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_sanidade_data_move_filhos ON public.sanidade;
CREATE TRIGGER trg_sanidade_data_move_filhos
    AFTER UPDATE OF data_manejo ON public.sanidade
    FOR EACH ROW EXECUTE FUNCTION public.trg_sanidade_data_move_filhos();
