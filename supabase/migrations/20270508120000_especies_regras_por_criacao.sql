-- Etapa 1, parte 1 das criações (docs/especies/ETAPA-1-DETALHE.md): uma linha de regras por espécie.
-- Só bovinos por enquanto: nada muda para quem usa. As telas têm a mesma tabela em src/constants/especies.ts.

do $guarda$
begin
  if md5(pg_get_functiondef('public.trg_set_especie_estoque()'::regprocedure)) <> 'e2c8f4924ae881bc05089f54f475fb73' then
    raise exception 'trg_set_especie_estoque mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
end
$guarda$;

create table public.especies (
  id text primary key,
  nome text not null,
  vende_por_arroba boolean not null,
  kg_por_arroba numeric not null check (kg_por_arroba > 0),
  rendimento_padrao_pct numeric not null,
  rendimento_min_pct numeric not null,
  rendimento_max_pct numeric not null,
  gestacao_padrao_dias integer not null,
  gestacao_min_dias integer not null,
  gestacao_max_dias integer not null,
  cobertura_ate_parto_max_dias integer not null,
  intervalo_entre_partos_min_dias integer not null,
  desmama_min_dias integer not null,
  desmama_max_dias integer not null,
  gmd_min_kg numeric not null,
  gmd_max_kg numeric not null,
  peso_min_kg numeric not null,
  peso_max_kg numeric not null,
  constraint especies_faixas_validas check (
    rendimento_min_pct <= rendimento_padrao_pct and rendimento_padrao_pct <= rendimento_max_pct
    and gestacao_min_dias <= gestacao_padrao_dias and gestacao_padrao_dias <= gestacao_max_dias
    and gestacao_max_dias <= cobertura_ate_parto_max_dias
    and desmama_min_dias < desmama_max_dias and gmd_min_kg < gmd_max_kg and peso_min_kg < peso_max_kg)
);
comment on table public.especies is 'Regras zootécnicas por espécie. Igual a src/constants/especies.ts; muda só por migration.';

insert into public.especies (
  id, nome, vende_por_arroba, kg_por_arroba,
  rendimento_padrao_pct, rendimento_min_pct, rendimento_max_pct,
  gestacao_padrao_dias, gestacao_min_dias, gestacao_max_dias,
  cobertura_ate_parto_max_dias, intervalo_entre_partos_min_dias,
  desmama_min_dias, desmama_max_dias, gmd_min_kg, gmd_max_kg, peso_min_kg, peso_max_kg
) values (
  'bovino', 'Bovinos', true, 15,
  52, 40, 65,
  285, 250, 320,
  330, 270,
  90, 365, 0.05, 2.5, 15, 1200
);

-- Regra do sistema, igual para todas as contas: quem está logado lê, ninguém grava pela tela.
alter table public.especies enable row level security;
revoke all on table public.especies from public, anon, authenticated;
grant select on table public.especies to authenticated, service_role;
create policy especies_leitura on public.especies for select to authenticated using (true);

-- Animal, lote e pasto sempre com uma espécie que existe (a migration 20270508110000 preencheu o que faltava).
alter table public.animais
  alter column especie_id set not null,
  alter column aptidao_id set not null,
  add constraint animais_especie_fk foreign key (especie_id) references public.especies (id);
alter table public.lotes
  alter column especie_id set not null,
  alter column aptidao_id set not null,
  add constraint lotes_especie_fk foreign key (especie_id) references public.especies (id);
alter table public.pastos
  alter column especie_id set not null,
  alter column aptidao_id set not null,
  add constraint pastos_especie_fk foreign key (especie_id) references public.especies (id);

-- Consumo de estoque: a espécie vem do animal ou do lote, em vez de ser sempre bovino.
CREATE OR REPLACE FUNCTION public.trg_set_especie_estoque()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
    -- Se for oriundo da pecuária, as colunas animal_id ou lote_pecuario_id estarão preenchidas
    -- Ou a string de origem terá os nomes do módulo
    IF NEW.animal_id IS NOT NULL OR 
       NEW.lote_pecuario_id IS NOT NULL OR 
       NEW.origem_destino ILIKE '%Manejo Sanitário%' OR 
       NEW.origem_destino ILIKE '%Nutrição%' OR 
       NEW.origem_destino ILIKE '%Relocação%' OR
       NEW.origem_destino ILIKE '%Bovino%'
    THEN
        IF NEW.especie_id IS NULL THEN
            -- do animal, senão do lote; sem nenhum dos dois, a criação padrão
            NEW.especie_id := COALESCE(
                (SELECT a.especie_id FROM public.animais a WHERE a.id = NEW.animal_id),
                (SELECT l.especie_id FROM public.lotes l WHERE l.id = NEW.lote_pecuario_id),
                'bovino');
        END IF;
        IF NEW.aptidao_id IS NULL THEN
            NEW.aptidao_id := COALESCE(
                (SELECT a.aptidao_id FROM public.animais a WHERE a.id = NEW.animal_id),
                (SELECT l.aptidao_id FROM public.lotes l WHERE l.id = NEW.lote_pecuario_id),
                'corte');
        END IF;
    END IF;
    
    RETURN NEW;
END;
$function$;
