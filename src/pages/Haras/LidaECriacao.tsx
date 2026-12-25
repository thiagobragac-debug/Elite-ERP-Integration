import React, { useMemo, useState } from 'react';
import { useNavigate } from 'react-router-dom';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { Check } from 'lucide-react';
import { EmptyState } from '../../components/Feedback/EmptyState';
import { FalhaAoCarregar } from '../../components/Feedback/FalhaAoCarregar';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { CHAVE_DO_LIMITE, useUsoDosAnimais } from '../../hooks/useLimiteAnimais';
import { usePermissions } from '../../hooks/usePermissions';
import { supabase } from '../../lib/supabase';
import { concordar } from '../../lib/concordar';
import { NOME_DO_USO, usoDoCavalo, usoSugerido, type UsoDoCavalo } from '../../utils/haras';
import { separarCavalos } from './gravarUsoDosCavalos';

interface Cavalo {
  id: string;
  brinco: string;
  nome: string | null;
  categoria: string | null;
  raca: string | null;
  funcao: string | null;
  registro_associacao: string | null;
  haras_uso: string | null;
}

const NO_HARAS = ['ATIVO', 'QUARENTENA', 'EM_EMBARQUE', 'EM_TRANSITO'];
const USOS: UsoDoCavalo[] = ['lida', 'criacao'];

/** Cada cavalo fica em Lida (conta na tropa do plano) ou em Criação (conta no Haras). Nada é digitado de novo. */
export const LidaECriacao: React.FC = () => {
  const navigate = useNavigate();
  const queryClient = useQueryClient();
  const { can } = usePermissions();
  const { applyFarmFilter, activeTenantId, activeFarmId } = useFarmFilter();
  const { linhas } = useUsoDosAnimais();
  const [escolhas, setEscolhas] = useState<Record<string, UsoDoCavalo>>({});
  const [salvando, setSalvando] = useState(false);
  const podeSeparar = can('haras', 'write') && can('bovinocultura_animais', 'write');

  const {
    data: cavalos = [],
    isLoading,
    isError,
    refetch,
  } = useQuery({
    queryKey: ['animal', 'haras-separar', activeTenantId, activeFarmId],
    enabled: !!activeTenantId,
    queryFn: async () => {
      const { data, error } = await applyFarmFilter(
        supabase
          .from('animais')
          .select('id, brinco, nome, categoria, raca, funcao, registro_associacao, haras_uso')
      )
        .eq('especie_id', 'equino')
        .in('status', NO_HARAS)
        .is('deleted_at', null)
        .order('brinco')
        .limit(1000);
      if (error) {
        throw error;
      }
      return (data ?? []) as Cavalo[];
    },
  });

  const uso = (c: Cavalo): UsoDoCavalo => escolhas[c.id] ?? usoSugerido(c);
  // sem marca no banco também é mudança: confirma a sugestão de Lida
  const mudancas = cavalos.filter((c) => c.haras_uso !== uso(c));
  const contas = useMemo(() => {
    const linha = (criacao: string) => linhas.find((l) => l.criacao === criacao);
    return { haras: linha('haras'), tropa: linha('tropa') };
  }, [linhas]);
  // a conta do plano soma as outras fazendas: parte do que já está gravado e aplica só o que muda aqui
  const paraCriacao = cavalos.reduce(
    (n, c) => n + Number(uso(c) === 'criacao') - Number(usoDoCavalo(c.haras_uso) === 'criacao'),
    0
  );
  const naCriacao = (contas.haras?.usados ?? 0) + paraCriacao;
  const naLida = (contas.tropa?.usados ?? 0) - paraCriacao;
  const limite = contas.haras?.limite ?? 0;
  const passou = limite > 0 && paraCriacao > 0 && naCriacao > limite;

  const confirmar = async () => {
    if (salvando || passou) {
      return;
    }
    setSalvando(true);
    try {
      if (mudancas.length > 0) {
        const n = await separarCavalos(mudancas.map((c) => ({ id: c.id, uso: uso(c) })));
        toast.success(concordar(`${n.toLocaleString('pt-BR')} animal(is) separado(s).`));
        queryClient.invalidateQueries({ queryKey: ['report'] });
        queryClient.invalidateQueries({ queryKey: ['animal'] });
        queryClient.invalidateQueries({ queryKey: [CHAVE_DO_LIMITE] });
      }
      navigate('/haras/plantel');
    } catch (e) {
      toast.error(e instanceof Error ? e.message : 'Não foi possível gravar.');
    } finally {
      setSalvando(false);
    }
  };

  return (
    <div className="animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[{ label: 'Haras', href: '/haras/plantel' }, { label: 'Lida e Criação' }]}
          />
          <h1 className="page-title">Lida e Criação</h1>
          <p className="page-subtitle">
            Os cavalos já estão aqui, com todo o histórico. Diga quais são da criação; dá para mudar
            depois.
          </p>
        </div>
        <div className="page-actions">
          <button
            type="button"
            className="glass-btn secondary"
            onClick={() => navigate('/haras/plantel')}
          >
            Fazer depois
          </button>
          {podeSeparar && (
            <button
              type="button"
              className="primary-btn"
              disabled={salvando || passou || cavalos.length === 0}
              onClick={confirmar}
            >
              <Check size={18} />
              {salvando ? 'Gravando...' : 'Confirmar'}
            </button>
          )}
        </div>
      </header>

      {isError ? (
        <FalhaAoCarregar oQue="os cavalos" aoTentar={refetch} />
      ) : !isLoading && cavalos.length === 0 ? (
        <EmptyState
          title="Nenhum cavalo nesta fazenda"
          description="Cadastre o primeiro no Plantel. Lá você já escolhe se ele é de Lida ou de Criação."
          actionLabel="Abrir o Plantel"
          onAction={() => navigate('/haras/plantel')}
        />
      ) : (
        <>
          <div className="haras-contas" aria-live="polite">
            <div className="haras-conta">
              <span>Criação: conta no Haras</span>
              <strong>
                {naCriacao.toLocaleString('pt-BR')}
                {limite > 0 && <small> de {limite.toLocaleString('pt-BR')}</small>}
              </strong>
              {passou && <em role="alert">Passou do limite do Haras.</em>}
            </div>
            <div className="haras-conta">
              <span>Lida: conta na tropa do plano</span>
              <strong>{Math.max(naLida, 0).toLocaleString('pt-BR')}</strong>
            </div>
          </div>
          <ul className="haras-separar">
            {cavalos.map((c) => (
              <li key={c.id}>
                <div>
                  <strong>{c.nome || c.brinco}</strong>
                  <span>
                    {[c.categoria, c.raca, c.funcao && `função ${c.funcao}`]
                      .filter(Boolean)
                      .join(' · ')}
                  </span>
                </div>
                <div
                  className="tauze-tab-group"
                  role="group"
                  aria-label={`Onde fica ${c.nome || c.brinco}`}
                >
                  {USOS.map((u) => (
                    <button
                      key={u}
                      type="button"
                      className={`tauze-tab-item ${uso(c) === u ? 'active' : ''}`}
                      aria-pressed={uso(c) === u}
                      disabled={!podeSeparar}
                      onClick={() => setEscolhas((e) => ({ ...e, [c.id]: u }))}
                    >
                      {NOME_DO_USO[u]}
                    </button>
                  ))}
                </div>
              </li>
            ))}
          </ul>
        </>
      )}
    </div>
  );
};
