import React, { useState } from 'react';
import toast from 'react-hot-toast';
import { Trash2 } from 'lucide-react';
import { TabelaResumo } from '../../components/DataTable/TabelaResumo';
import { FalhaAoCarregar } from '../../components/Feedback/FalhaAoCarregar';
import { useConfirm } from '../../contexts/ConfirmContext';
import { usePermissions } from '../../hooks/usePermissions';
import { supabase } from '../../lib/supabase';
import { formatDateBR } from '../../utils/date';
import { mensagemAmigavel } from '../../utils/erros';
import { textoDoControle } from '../../utils/haras';
import { useRelerReproducao } from './PaineisDaReproducao';
import { useControlesDaEgua, type ControleGravado } from './useReproducaoDoHaras';

/** Controles da égua na ficha. Lançou errado: apaga e lança de novo. */
export const ControlesDaEgua: React.FC<{ animalId: string }> = ({ animalId }) => {
  const { data = [], isLoading, isError, refetch } = useControlesDaEgua(animalId, true);
  const { confirm } = useConfirm();
  const { can } = usePermissions();
  const reler = useRelerReproducao();
  const [apagando, setApagando] = useState<string | null>(null);
  const podeApagar = can('haras', 'write') && can('bovinocultura_reproducao', 'delete');

  const apagar = async (c: ControleGravado) => {
    const ok = await confirm({
      title: 'Excluir este controle?',
      description: `Controle de ${formatDateBR(c.data)}.${c.evento_id ? ' A cobertura lançada com ele também é excluída.' : ''} O próximo passo da égua é calculado de novo.`,
      confirmText: 'Excluir',
      cancelText: 'Cancelar',
      variant: 'danger',
    });
    if (!ok) {
      return;
    }
    setApagando(c.id);
    const { error } = await supabase.rpc('haras_controle_excluir', { p_id: c.id });
    setApagando(null);
    if (error) {
      toast.error(mensagemAmigavel(error));
      return;
    }
    toast.success('Controle excluído.');
    reler();
  };

  if (isError) {
    return <FalhaAoCarregar oQue="os controles" aoTentar={refetch} />;
  }
  return (
    <TabelaResumo
      titulo="Controles"
      linhas={data}
      chave={(c) => c.id}
      vazio={isLoading ? 'Carregando...' : 'Nenhum controle lançado.'}
      colunas={[
        { titulo: 'Dia', valor: (c) => formatDateBR(c.data) },
        {
          titulo: 'O que foi visto e feito',
          valor: (c) => {
            const { principal, resto } = textoDoControle(c);
            return (
              <div className="haras-celula">
                <span>{[principal, ...resto].join(', ')}</span>
                {c.observacao && <span className="sub-meta">{c.observacao}</span>}
              </div>
            );
          },
        },
        { titulo: 'Garanhão', valor: (c) => c.garanhao_nome || 'Não informado' },
        ...(podeApagar
          ? [
              {
                titulo: 'Ações',
                valor: (c: ControleGravado) => (
                  <button
                    type="button"
                    className="action-dot delete"
                    title="Excluir"
                    aria-label={`Excluir o controle de ${formatDateBR(c.data)}`}
                    disabled={apagando === c.id}
                    onClick={() => void apagar(c)}
                  >
                    <Trash2 size={18} />
                  </button>
                ),
              },
            ]
          : []),
      ]}
    />
  );
};
