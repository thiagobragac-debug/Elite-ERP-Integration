import { concordar, quantos } from '../../../lib/concordar';
import React from 'react';
import { useQuery } from '@tanstack/react-query';
import { useNavigate } from 'react-router-dom';
import { Baby } from 'lucide-react';
import { supabase } from '../../../lib/supabase';
import { useFarmFilter } from '../../../hooks/useFarmFilter';
import { formatDateBR } from '../../../utils/date';
import { ordemDeParto } from '../../../constants/livestock';
import { buscarAnimalPorBrinco } from '../../../lib/animalPorBrinco';

interface CriaFicha {
  id: string;
  brinco: string | null;
  sexo: string | null;
  data_nascimento: string | null;
  peso_nascimento: number | null;
  peso_desmama: number | null;
  peso_ajustado_205: number | null;
  status: string | null;
}

interface FichaReprodutivaDados {
  tipo: 'FEMEA' | 'MACHO';
  situacao?: string;
  previsao_parto?: string | null;
  partos?: number;
  ultimo_parto?: string | null;
  iep_medio_dias?: number | null;
  iep_ultimo_dias?: number | null;
  dias_em_aberto?: number | null;
  crias?: CriaFicha[];
  kg_desmamados?: number;
  crias_desmamadas?: number;
  monta?: {
    coberturas?: number;
    prenhas?: number;
    vazias?: number;
    sem_diagnostico?: number;
    taxa_pct?: number | null;
  };
  filhos?: CriaFicha[];
}

const SITUACAO: Record<string, string> = {
  PRENHA: 'Prenha',
  COBERTA_SEM_DIAGNOSTICO: 'Coberta, aguardando diagnóstico',
  VAZIA: 'Vazia',
  PARIDA: 'Parida, ainda sem nova cobertura',
  SEM_HISTORICO: 'Sem histórico reprodutivo',
};

const kg = (v?: number | null) => (v == null ? '—' : `${Number(v).toFixed(0)} kg`);

/** Brinco do pai/mãe que vira link quando o animal existe no tenant (REP-23). */
export const BrincoComLink: React.FC<{
  brinco?: string | null;
  /** Vínculo já gravado: vale mais que o texto do brinco. */
  animalId?: string | null;
  sexo?: 'M' | 'F';
  fazendaId?: string | null;
}> = ({ brinco, animalId, sexo, fazendaId }) => {
  const navigate = useNavigate();
  const { activeTenantId } = useFarmFilter();
  const codigo = (brinco ?? '').trim();
  const { data: achado } = useQuery({
    queryKey: ['animal_por_brinco', activeTenantId, codigo, sexo, fazendaId],
    enabled: !!activeTenantId && !!codigo && !animalId,
    queryFn: async () => {
      const r = await buscarAnimalPorBrinco(codigo, {
        tenantId: activeTenantId as string,
        fazendaId,
        sexo,
      });
      return r.tipo === 'achado' ? r.animal.id : null;
    },
  });
  const id = animalId || achado;
  if (!codigo) {
    return <span>-</span>;
  }
  if (!id) {
    return <span>{codigo}</span>;
  }
  return (
    <button
      type="button"
      onClick={() => navigate(`/rebanho/animal/${id}`)}
      style={{
        background: 'none',
        border: 0,
        padding: 0,
        cursor: 'pointer',
        color: 'hsl(var(--primary))',
        fontWeight: 700,
        textDecoration: 'underline',
      }}
    >
      {codigo}
    </button>
  );
};

/**
 * Vida reprodutiva da matriz (partos, intervalo, dias em aberto, crias) ou progênie do touro.
 * Os números vêm do servidor (`animal_ficha_reprodutiva`); some quando o animal não tem o que mostrar.
 */
export const FichaReprodutiva: React.FC<{
  animalId: string;
  /** O que mostrar no lugar quando não há nada. Sem isto o quadro some. */
  vazio?: React.ReactNode;
}> = ({ animalId, vazio = null }) => {
  const navigate = useNavigate();
  const { activeTenantId } = useFarmFilter();
  const { data, isLoading } = useQuery({
    queryKey: ['animal_ficha_reprodutiva', activeTenantId, animalId],
    enabled: !!activeTenantId && !!animalId,
    queryFn: async () => {
      const { data: r, error } = await supabase.rpc('animal_ficha_reprodutiva', {
        p_animal_id: animalId,
      });
      if (error) {
        return null;
      }
      return r as FichaReprodutivaDados;
    },
  });
  if (!data) {
    return isLoading ? null : vazio;
  }
  const macho = data.tipo === 'MACHO';
  const lista = (macho ? data.filhos : data.crias) ?? [];
  const semNada = macho
    ? !(data.monta?.coberturas ?? 0) && lista.length === 0
    : data.situacao === 'SEM_HISTORICO' && lista.length === 0;
  if (semNada) {
    return vazio;
  }

  const item = (rotulo: string, valor: React.ReactNode) => (
    <div className="info-item">
      <label>{rotulo}</label>
      <span>{valor}</span>
    </div>
  );

  return (
    <section className="info-panel" aria-label="Ficha reprodutiva">
      <div className="panel-header">
        <h3>{macho ? 'Reprodutor: monta e progênie' : 'Vida reprodutiva'}</h3>
        <Baby size={18} />
      </div>
      <div className="info-list">
        {macho ? (
          <>
            {item('Coberturas', data.monta?.coberturas ?? 0)}
            {item('Prenhas / vazias', `${data.monta?.prenhas ?? 0} / ${data.monta?.vazias ?? 0}`)}
            {item(
              'Taxa de concepção',
              data.monta?.taxa_pct == null ? '—' : `${data.monta.taxa_pct}%`
            )}
            {item('Filhos cadastrados', lista.length)}
          </>
        ) : (
          <>
            {item('Situação atual', SITUACAO[data.situacao ?? ''] ?? data.situacao)}
            {data.previsao_parto && item('Previsão de parto', formatDateBR(data.previsao_parto))}
            {item('Partos', data.partos ?? 0)}
            {item('Ordem de parto', ordemDeParto(data.partos))}
            {item('Último parto', data.ultimo_parto ? formatDateBR(data.ultimo_parto) : '—')}
            {item(
              'Intervalo entre partos',
              data.iep_medio_dias == null
                ? '—'
                : `${quantos(data.iep_medio_dias, 'dia', 'dias')} (médio) · ${data.iep_ultimo_dias} (último)`
            )}
            {item('Dias em aberto', data.dias_em_aberto ?? '—')}
            {item(
              'Desmamados',
              concordar(`${data.crias_desmamadas ?? 0} cria(s) · ${kg(data.kg_desmamados)}`)
            )}
          </>
        )}
      </div>
      {lista.length > 0 && (
        <div style={{ marginTop: 12 }}>
          <label style={{ fontSize: 11, fontWeight: 800 }}>{macho ? 'Filhos' : 'Crias'}</label>
          <ul style={{ listStyle: 'none', margin: '6px 0 0', padding: 0, display: 'grid', gap: 4 }}>
            {lista.map((c) => (
              <li key={c.id} style={{ fontSize: 13 }}>
                <button
                  type="button"
                  onClick={() => navigate(`/rebanho/animal/${c.id}`)}
                  style={{
                    background: 'none',
                    border: 0,
                    padding: 0,
                    cursor: 'pointer',
                    color: 'hsl(var(--primary))',
                    fontWeight: 700,
                  }}
                >
                  #{c.brinco ?? 'sem brinco'}
                </button>{' '}
                <span style={{ color: 'hsl(var(--text-muted))' }}>
                  · {c.sexo === 'F' ? 'fêmea' : 'macho'}
                  {c.data_nascimento ? ` · nasc. ${formatDateBR(c.data_nascimento)}` : ''}
                  {!macho ? ` · nasc. ${kg(c.peso_nascimento)} · desm. ${kg(c.peso_desmama)}` : ''}
                  {c.peso_ajustado_205 != null ? ` · 205d ${kg(c.peso_ajustado_205)}` : ''}
                  {c.status ? ` · ${String(c.status).toLowerCase()}` : ''}
                </span>
              </li>
            ))}
          </ul>
        </div>
      )}
    </section>
  );
};
