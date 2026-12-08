import React, { useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { useNavigate } from 'react-router-dom';
import { CheckCircle2, Circle, ChevronRight, X, Rocket } from 'lucide-react';
import { supabase } from '../../../lib/supabase';
import { useFarmFilter } from '../../../hooks/useFarmFilter';

interface Passo {
  id: string;
  titulo: string;
  descricao: string;
  href: string;
  feito: boolean;
}

/** Contagem só do que o produtor já cadastrou (head:true, não baixa linhas). */
async function contar(
  tabela: 'fazendas' | 'pastos' | 'lotes' | 'animais' | 'pesagens' | 'sanidade',
  tenantId: string,
  semExcluidos: boolean
): Promise<number> {
  let q = supabase
    .from(tabela)
    .select('id', { count: 'exact', head: true })
    .eq('tenant_id', tenantId);
  if (semExcluidos) {
    q = q.is('deleted_at', null);
  }
  const { count, error } = await q;
  if (error) {
    // Falha de leitura não pode virar "passo pendente" enganoso: propaga e o card some
    throw error;
  }
  return count ?? 0;
}

/** Fecha o card para este tenant (guardado só neste navegador). */
const chaveDispensa = (tenantId: string) => `tauze_onboarding_bovino_dispensado_${tenantId}`;

/**
 * Checklist de primeiros passos da Bovinocultura. Calcula cada passo pelo que já existe
 * no banco (nada é "marcado à mão"), some sozinho quando tudo está pronto e pode ser
 * dispensado. Pensado para o produtor que acabou de criar a conta e não sabe por onde começar.
 */
export const OnboardingChecklist: React.FC = () => {
  const { activeTenantId } = useFarmFilter();
  const navigate = useNavigate();
  const [dispensado, setDispensado] = useState(() =>
    activeTenantId ? localStorage.getItem(chaveDispensa(activeTenantId)) === '1' : false
  );

  const { data: passos } = useQuery({
    queryKey: ['onboarding_bovinocultura', activeTenantId],
    enabled: !!activeTenantId && !dispensado,
    staleTime: 60_000,
    queryFn: async (): Promise<Passo[]> => {
      const t = activeTenantId as string;
      const [fazendas, pastos, lotes, animais, pesagens, sanidade] = await Promise.all([
        contar('fazendas', t, false),
        contar('pastos', t, true),
        contar('lotes', t, true),
        contar('animais', t, true),
        contar('pesagens', t, true),
        contar('sanidade', t, true),
      ]);
      return [
        {
          id: 'fazenda',
          titulo: 'Cadastre sua fazenda',
          descricao: 'Nome, área e localização: tudo no sistema fica ligado a ela.',
          href: '/admin/configuracoes',
          feito: fazendas > 0,
        },
        {
          id: 'pasto',
          titulo: 'Cadastre os pastos',
          descricao: 'Área em hectares e capacidade: base da lotação (UA/ha).',
          href: '/bovinocultura/pasto',
          feito: pastos > 0,
        },
        {
          id: 'lote',
          titulo: 'Crie um lote',
          descricao: 'Agrupe os animais por fase (recria, engorda, matrizes…).',
          href: '/bovinocultura/lote',
          feito: lotes > 0,
        },
        {
          id: 'animal',
          titulo: 'Cadastre ou importe os animais',
          descricao: 'Um a um, em lote ou importando a planilha do rebanho.',
          href: '/bovinocultura/animal',
          feito: animais > 0,
        },
        {
          id: 'pesagem',
          titulo: 'Registre a primeira pesagem',
          descricao: 'Com duas pesagens o sistema já calcula o ganho médio diário (GMD).',
          href: '/bovinocultura/pesagem',
          feito: pesagens > 0,
        },
        {
          id: 'sanidade',
          titulo: 'Lance um manejo sanitário',
          descricao: 'Vacina ou vermífugo: a carência de abate passa a ser controlada.',
          href: '/bovinocultura/sanidade',
          feito: sanidade > 0,
        },
      ];
    },
  });

  if (!activeTenantId || dispensado || !passos) {
    return null;
  }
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
            {feitos} de {passos.length} concluídos — o painel fica completo conforme você cadastra.
          </div>
        </div>
        <button
          type="button"
          aria-label="Dispensar primeiros passos"
          title="Dispensar"
          onClick={() => {
            localStorage.setItem(chaveDispensa(activeTenantId), '1');
            setDispensado(true);
          }}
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

      <ul style={{ listStyle: 'none', margin: 0, padding: 0, display: 'grid', gap: 6 }}>
        {passos.map((p) => (
          <li key={p.id}>
            <button
              type="button"
              onClick={() => navigate(p.href)}
              style={{
                width: '100%',
                display: 'flex',
                alignItems: 'center',
                gap: 10,
                padding: '8px 10px',
                borderRadius: 10,
                border:
                  p.id === proximo?.id
                    ? '1px solid hsl(var(--brand) / 0.5)'
                    : '1px solid transparent',
                background: p.id === proximo?.id ? 'hsl(var(--brand) / 0.06)' : 'transparent',
                cursor: 'pointer',
                textAlign: 'left',
                color: 'inherit',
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
              {!p.feito && <ChevronRight size={16} color="hsl(var(--text-muted))" />}
            </button>
          </li>
        ))}
      </ul>
    </section>
  );
};
