import React from 'react';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useNavigate } from 'react-router-dom';
import { CheckCircle2, Circle, ChevronRight, X, Rocket } from 'lucide-react';
import { supabase } from '../../lib/supabase';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { usePermissions } from '../../hooks/usePermissions';
import { fazendaFoiConfigurada, montarPassos } from './passosDeImplantacao';
import { SistemaProducao } from './SistemaProducao';
import { filaDoPainel } from '../../lib/filaDeConsultas';
import { ESPECIE_DO_CADASTRO } from '../../constants/especies';
import { especiesDaFazenda } from '../../utils/especiesDaFazenda';

type TabelaContada = 'pastos' | 'lotes' | 'animais' | 'contas_bancarias' | 'depositos' | 'profiles';

/** Entradas de "Estoque inicial" já lançadas (o razão só cresce, então basta contar). */
async function contarSaldosIniciais(tenantId: string) {
  const { count, error } = await supabase
    .from('movimentacoes_estoque')
    .select('id', { count: 'exact', head: true })
    .eq('tenant_id', tenantId)
    .eq('tipo', 'ENTRADA')
    .eq('motivo', 'ESTOQUE_INICIAL');
  if (error) {
    throw error;
  }
  return count ?? 0;
}

async function contar(tabela: TabelaContada, tenantId: string, semExcluidos: boolean) {
  let q = supabase
    .from(tabela)
    .select('id', { count: 'exact', head: true })
    .eq('tenant_id', tenantId);
  if (semExcluidos) {
    q = q.is('deleted_at', null);
  }
  const { count, error } = await q;
  if (error) {
    // falha de leitura não pode virar "passo pendente" enganoso: o card some
    throw error;
  }
  return count ?? 0;
}

/**
 * Assistente do primeiro dia (SAAS-15). Fica no topo do painel para quem administra a conta,
 * até concluir os oito passos ou ser dispensado. A dispensa vai em tenants.settings
 * (vale para todos os aparelhos e usuários da empresa), não em localStorage.
 */

export const PrimeirosPassos: React.FC = () => {
  const { activeTenantId } = useFarmFilter();
  const { can } = usePermissions();
  const navigate = useNavigate();
  const qc = useQueryClient();
  const podeAdministrar = can('admin_config', 'write');

  const { data } = useQuery({
    queryKey: ['primeiros_passos', activeTenantId],
    enabled: !!activeTenantId && podeAdministrar,
    staleTime: 60_000,
    // nove contagens: ficam por último, depois dos números do painel
    queryFn: () =>
      filaDoPainel(4, async () => {
        const t = activeTenantId as string;
        const tenantRes = await supabase
          .from('tenants')
          .select('settings')
          .eq('id', t)
          .maybeSingle();
        if (tenantRes.error) {
          throw tenantRes.error;
        }
        const settings = (tenantRes.data?.settings ?? {}) as Record<string, unknown>;
        if (settings.primeiros_passos_dispensado === true) {
          return null; // dispensado: não conta nada
        }
        const [fazendasRes, pastos, lotes, animais, contas, depositos, estoque, usuarios] =
          await Promise.all([
            // tudo: `especies` só existe depois da migration da etapa 3 das criações
            supabase.from('fazendas').select('*').eq('tenant_id', t),
            contar('pastos', t, true),
            contar('lotes', t, true),
            contar('animais', t, true),
            contar('contas_bancarias', t, false),
            contar('depositos', t, false),
            contarSaldosIniciais(t),
            contar('profiles', t, false),
          ]);
        if (fazendasRes.error) {
          throw fazendasRes.error;
        }
        return {
          sistema: String(settings.sistema_producao ?? ''),
          cria: (fazendasRes.data ?? []).flatMap((f: { especies?: unknown }) =>
            especiesDaFazenda(f.especies)
          ),
          lotes,
          passos: montarPassos({
            fazendaConfigurada: fazendaFoiConfigurada(fazendasRes.data ?? []),
            pastos,
            lotes,
            animais,
            contas,
            depositos,
            saldosIniciais: estoque,
            usuarios,
          }),
        };
      }),
  });

  const dispensar = useMutation({
    mutationFn: async () => {
      const t = activeTenantId as string;
      const { data: atual, error: e1 } = await supabase
        .from('tenants')
        .select('settings')
        .eq('id', t)
        .maybeSingle();
      if (e1) {
        throw e1;
      }
      const settings = { ...((atual?.settings ?? {}) as Record<string, unknown>) };
      settings.primeiros_passos_dispensado = true;
      const { error } = await supabase.from('tenants').update({ settings }).eq('id', t);
      if (error) {
        throw error;
      }
    },
    onSuccess: () => qc.invalidateQueries({ queryKey: ['primeiros_passos', activeTenantId] }),
  });

  if (!activeTenantId || !podeAdministrar || !data) {
    return null;
  }
  const { passos } = data;
  const feitos = passos.filter((p) => p.feito).length;
  if (feitos === passos.length) {
    return null;
  }
  const proximo = passos.find((p) => !p.feito);
  const pct = Math.round((feitos / passos.length) * 100);

  return (
    <section
      aria-label="Primeiros passos"
      style={{
        background: 'hsl(var(--bg-card))',
        border: '1px solid hsl(var(--border))',
        borderRadius: 16,
        padding: 20,
        marginBottom: 20,
      }}
    >
      <div style={{ display: 'flex', alignItems: 'center', gap: 12, marginBottom: 12 }}>
        <Rocket size={20} color="hsl(var(--brand))" />
        <div style={{ flex: 1 }}>
          <div style={{ fontWeight: 800, fontSize: 15 }}>Primeiros passos</div>
          <div style={{ fontSize: 12, color: 'hsl(var(--text-muted))' }}>
            {feitos} de {passos.length} concluídos — os indicadores aparecem conforme você cadastra.
          </div>
        </div>
        <button
          type="button"
          aria-label="Dispensar primeiros passos"
          title="Dispensar (vale para toda a empresa)"
          disabled={dispensar.isPending}
          onClick={() => dispensar.mutate()}
          style={{
            background: 'none',
            border: 'none',
            cursor: 'pointer',
            color: 'hsl(var(--text-muted))',
          }}
        >
          <X size={16} />
        </button>
      </div>
      <div
        role="progressbar"
        aria-valuenow={pct}
        aria-valuemin={0}
        aria-valuemax={100}
        style={{
          height: 6,
          borderRadius: 4,
          background: 'hsl(var(--bg-secondary))',
          marginBottom: 14,
        }}
      >
        <div
          style={{
            width: `${pct}%`,
            height: '100%',
            borderRadius: 4,
            background: 'hsl(var(--brand))',
            transition: 'width .3s',
          }}
        />
      </div>
      {data.cria.includes(ESPECIE_DO_CADASTRO.especie_id) && (
        <SistemaProducao
          tenantId={activeTenantId}
          atual={data.sistema}
          semLotes={data.lotes === 0}
          soGado={data.cria.every((e) => e === ESPECIE_DO_CADASTRO.especie_id)}
        />
      )}
      <ul style={{ listStyle: 'none', margin: 0, padding: 0, display: 'grid', gap: 6 }}>
        {passos.map((p) => {
          const atual = p.id === proximo?.id;
          return (
            <li
              key={p.id}
              style={{
                display: 'flex',
                alignItems: 'center',
                gap: 10,
                padding: '8px 10px',
                borderRadius: 10,
                border: atual ? '1px solid hsl(var(--brand) / 0.5)' : '1px solid transparent',
                background: atual ? 'hsl(var(--brand) / 0.06)' : 'transparent',
              }}
            >
              {p.feito ? (
                <CheckCircle2 size={18} color="hsl(142 76% 45%)" />
              ) : (
                <Circle size={18} color="hsl(var(--text-muted))" />
              )}
              <span style={{ flex: 1 }}>
                <span
                  style={{
                    display: 'block',
                    fontSize: 13,
                    fontWeight: 700,
                    textDecoration: p.feito ? 'line-through' : 'none',
                    opacity: p.feito ? 0.6 : 1,
                  }}
                >
                  {p.titulo}
                </span>
                {!p.feito && (
                  <span style={{ display: 'block', fontSize: 11, color: 'hsl(var(--text-muted))' }}>
                    {p.descricao}
                  </span>
                )}
              </span>
              {!p.feito && p.alternativa && (
                <button
                  type="button"
                  onClick={() => navigate(p.alternativa!.href)}
                  style={{
                    background: 'none',
                    border: 'none',
                    cursor: 'pointer',
                    fontSize: 12,
                    color: 'hsl(var(--text-muted))',
                    textDecoration: 'underline',
                  }}
                >
                  {p.alternativa.rotulo}
                </button>
              )}
              {!p.feito && (
                <button
                  type="button"
                  onClick={() => navigate(p.href)}
                  style={{
                    display: 'inline-flex',
                    alignItems: 'center',
                    gap: 4,
                    padding: '6px 12px',
                    borderRadius: 8,
                    border: '1px solid hsl(var(--brand) / 0.5)',
                    background: 'transparent',
                    cursor: 'pointer',
                    fontSize: 12,
                    fontWeight: 700,
                    color: 'inherit',
                  }}
                >
                  {p.acao}
                  <ChevronRight size={14} />
                </button>
              )}
            </li>
          );
        })}
      </ul>
    </section>
  );
};
