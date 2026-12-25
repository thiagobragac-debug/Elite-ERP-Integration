import { concordar } from '../../../lib/concordar';
import React, { useMemo, useState } from 'react';
import { AlertTriangle, Scissors, Ban } from 'lucide-react';
import { SidePanel } from '../../../components/Layout/SidePanel';
import toast from 'react-hot-toast';
import { supabase } from '../../../lib/supabase';
import {
  chamarRpcOuGuardar,
  novaChave,
  type CastracaoPayload,
} from '../../../lib/offlineJobHandlers';
import { getTodayStr } from '../../../utils/date';
import { animalPodeReceberBaixa } from '../../../utils/animalUtils';

export type AcaoCurral = 'CASTRAR' | 'MARCAR_DESCARTE' | 'DESMARCAR_DESCARTE';

interface Props {
  isOpen: boolean;
  onClose: () => void;
  acao: AcaoCurral;
  animals: {
    id: string;
    brinco?: string;
    status?: string;
    sexo?: string;
    castrado?: boolean | null;
    finalidade?: string | null;
  }[];
  activeTenantId: string;
  onSuccess: (alterados: number, acao: AcaoCurral) => void;
}

const METODOS = [
  { id: 'CIRURGICA', label: 'Cirúrgica' },
  { id: 'BURDIZZO', label: 'Burdizzo' },
  { id: 'ELASTRADOR', label: 'Elastrador' },
  { id: 'IMUNOCASTRACAO', label: 'Imunocastração' },
] as const;

/**
 * Manejos de curral que mudam a classificação do animal (PCT-20): castração em lote (REB-10, só machos
 * inteiros) e marca de descarte (REB-12: o animal continua no rebanho, com selo, até ser vendido ou abatido).
 */
export const CastracaoDescarteModal: React.FC<Props> = ({
  isOpen,
  onClose,
  acao,
  animals,
  activeTenantId,
  onSuccess,
}) => {
  const [data, setData] = useState(getTodayStr());
  const [metodo, setMetodo] = useState<string>('CIRURGICA');
  const [observacao, setObservacao] = useState('');
  const [salvando, setSalvando] = useState(false);
  const [erro, setErro] = useState<string | null>(null);

  const [abertoAntes, setAbertoAntes] = useState(false);
  if (abertoAntes !== isOpen) {
    setAbertoAntes(isOpen);
    if (isOpen) {
      setData(getTodayStr());
      setMetodo('CIRURGICA');
      setObservacao('');
      setErro(null);
    }
  }

  const castrar = acao === 'CASTRAR';
  const desmarcar = acao === 'DESMARCAR_DESCARTE';
  const elegiveis = useMemo(
    () =>
      animals.filter((a) => {
        if (!animalPodeReceberBaixa(a.status)) {
          return false;
        }
        if (castrar) {
          return a.sexo === 'M' && !a.castrado;
        }
        const emDescarte = String(a.finalidade ?? '').toLowerCase() === 'descarte';
        return desmarcar ? emDescarte : !emDescarte;
      }),
    [animals, castrar, desmarcar]
  );
  const ignorados = animals.length - elegiveis.length;
  const hoje = getTodayStr();
  const exigeMotivo = acao === 'MARCAR_DESCARTE';
  const bloqueado =
    elegiveis.length === 0 ||
    (castrar && (!data || data > hoje)) ||
    (exigeMotivo && observacao.trim().length < 3);

  const handleSubmit = async (e?: React.FormEvent) => {
    e?.preventDefault();
    if (bloqueado || salvando) {
      return;
    }
    setSalvando(true);
    setErro(null);
    try {
      const ids = elegiveis.map((a) => a.id);
      if (castrar) {
        // Sem sinal a castração fica guardada no aparelho e sobe sozinha (mesma chave: não duplica).
        const chave = novaChave();
        const payload: CastracaoPayload = {
          chave,
          tenantId: activeTenantId as string,
          animalIds: ids,
          data,
          metodo,
          observacao: observacao.trim() || null,
        };
        const resp = await chamarRpcOuGuardar({
          kind: 'castrar_animais',
          nome: 'rpc_registrar_castracao_idem',
          original: 'rpc_registrar_castracao',
          params: {
            p_tenant_id: activeTenantId,
            p_animal_ids: ids,
            p_data: data,
            p_metodo: metodo,
            p_observacao: observacao.trim() || null,
          },
          ctx: {
            tenantId: activeTenantId as string,
            chave,
            label: concordar(`Castração · ${ids.length} animal(is)`),
            payload,
          },
        });
        if (resp.queued) {
          toast(
            'Sem sinal: a castração ficou guardada neste aparelho e será enviada quando houver conexão.',
            {
              icon: '📴',
            }
          );
          onClose();
          return;
        }
        if (resp.error) {
          throw new Error(resp.error.message);
        }
        onSuccess(Number(resp.data?.castrados ?? ids.length), acao);
        return;
      }
      const { data: res, error } = await supabase.rpc('rpc_marcar_descarte', {
        p_tenant_id: activeTenantId,
        p_animal_ids: ids,
        p_marcar: !desmarcar,
        p_motivo: observacao.trim() || null,
      });
      if (error) {
        throw error;
      }
      const r = res as { atualizados?: number } | null;
      onSuccess(Number(r?.atualizados ?? ids.length), acao);
    } catch (err: any) {
      setErro(err?.message || 'Não foi possível salvar.');
    } finally {
      setSalvando(false);
    }
  };

  const titulo = castrar ? 'Castração' : desmarcar ? 'Desmarcar descarte' : 'Marcar para descarte';
  const Icone = castrar ? Scissors : Ban;

  return (
    <SidePanel
      size="medium"
      isOpen={isOpen}
      onClose={onClose}
      onCancel={onClose}
      onSubmit={handleSubmit}
      title={titulo}
      subtitle={concordar(`${elegiveis.length} animal(is)`)}
      icon={Icone}
      iconSubmit={Icone}
      submitLabel="Confirmar"
      loading={salvando}
      submitDisabled={bloqueado}
      submitDisabledHint="Preencha os campos obrigatórios e selecione animais elegíveis"
    >
      <div style={{ display: 'flex', flexDirection: 'column', gap: '16px' }}>
        {castrar && (
          <>
            <div className="tauze-field-group">
              <label className="tauze-label">Data da castração *</label>
              <input
                type="date"
                className="tauze-input"
                value={data}
                max={hoje}
                onChange={(e) => setData(e.target.value)}
              />
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label">Método</label>
              <div className="tauze-tab-group" style={{ flexWrap: 'wrap' }}>
                {METODOS.map((m) => (
                  <button
                    key={m.id}
                    type="button"
                    className={`tauze-tab-item ${metodo === m.id ? 'active' : ''}`}
                    onClick={() => setMetodo(m.id)}
                  >
                    {m.label}
                  </button>
                ))}
              </div>
            </div>
          </>
        )}
        {!desmarcar && (
          <div className="tauze-field-group">
            <label className="tauze-label">
              {exigeMotivo ? 'Motivo do descarte *' : 'Observação'}
            </label>
            <textarea
              className="tauze-input"
              rows={3}
              maxLength={300}
              placeholder={exigeMotivo ? 'Ex.: matriz vazia, reprodutor velho' : 'Opcional'}
              value={observacao}
              onChange={(e) => setObservacao(e.target.value)}
            />
          </div>
        )}
        <div style={{ fontSize: '12px', lineHeight: 1.6 }}>
          {castrar
            ? 'Cada animal ganha o registro "Castração" na linha do tempo e a categoria é recalculada (garrote vira novilho; boi segue boi).'
            : desmarcar
              ? 'A finalidade anterior do animal é restaurada.'
              : 'O animal continua no rebanho, com o selo DESCARTE, até ser vendido ou abatido. Não é baixa.'}
        </div>
        {ignorados > 0 && (
          <div style={{ color: '#b45309', fontSize: '12px', display: 'flex', gap: '6px' }}>
            <AlertTriangle size={14} style={{ flexShrink: 0, marginTop: '2px' }} />
            {concordar(
              `${ignorados} animal(is) da seleção foram desconsiderados${castrar ? ' (fêmeas, já castrados ou fora do rebanho).' : '.'}`
            )}
          </div>
        )}
        {erro && (
          <div role="alert" style={{ color: '#ef4444', fontSize: '12px', fontWeight: 600 }}>
            {erro}
          </div>
        )}
      </div>
    </SidePanel>
  );
};
