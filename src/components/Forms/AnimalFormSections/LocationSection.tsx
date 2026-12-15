import React from 'react';
import { Building2, Award, MapPin, AlertTriangle } from 'lucide-react';
import { SearchableSelect } from '../SearchableSelect';
import { PASTURE_STATUS, carenciaDoPasto } from '../../../constants/livestock';
import { useParametrosPecuaria } from '../../../hooks/useParametrosPecuaria';

/**
 * Motivo pelo qual o pasto não pode receber animais (o servidor bloqueia o mesmo caso).
 * Retorna null quando o pasto está liberado.
 */
export function motivoPastoBloqueado(pasto: any, diasAdubacao?: number): string | null {
  if (!pasto) {
    return null;
  }
  if (pasto.status === PASTURE_STATUS.RENOVATION) {
    return 'está em reforma';
  }
  const carencia = carenciaDoPasto(pasto, new Date(), diasAdubacao);
  if (carencia.ativa) {
    return `está em carência de ${carencia.origem} por mais ${carencia.diasRestantes} dia(s)`;
  }
  return null;
}

interface LocationSectionProps {
  formData: any;
  setFormData: (data: any) => void;
  fazendas: any[];
  lotes: any[];
  pastos: any[];
  loadingFazendas: boolean;
  loadingLotes: boolean;
  loadingPastos: boolean;
  /** Pasto atual do animal em edição: manter nele não é uma nova alocação, então não é bloqueado. */
  pastoOriginalId?: string | null;
  /** Animal que já tem fazenda: só troca pelo romaneio de transferência (o servidor recusa igual). */
  fazendaTravada?: boolean;
}

export const LocationSection: React.FC<LocationSectionProps> = ({
  formData,
  setFormData,
  fazendas,
  lotes,
  pastos,
  loadingFazendas,
  loadingLotes,
  loadingPastos,
  pastoOriginalId,
  fazendaTravada = false,
}) => {
  const { carenciaAdubacaoDias } = useParametrosPecuaria();
  const pastoSelecionado = pastos.find((p) => String(p.id) === String(formData.pasto_id));
  const motivoSelecionado =
    pastoSelecionado && String(pastoSelecionado.id) !== String(pastoOriginalId ?? '')
      ? motivoPastoBloqueado(pastoSelecionado, carenciaAdubacaoDias)
      : null;
  return (
    <div className="tauze-input-grid grid-col-3">
      <div className="tauze-field-group">
        <label className="tauze-label">
          <Building2 size={14} /> {fazendaTravada ? 'Fazenda' : 'Fazenda de Destino'}
        </label>
        <SearchableSelect
          value={formData.fazenda_id}
          onChange={(val: any) =>
            setFormData({ ...formData, fazenda_id: val, pasto_id: '', lote_id: '' })
          }
          disabled={loadingFazendas || fazendaTravada}
          options={[
            {
              value: '',
              label: loadingFazendas ? 'Carregando fazendas...' : 'Selecionar Fazenda...',
            },
            ...fazendas.map((f) => ({ value: String(f.id), label: f.nome })),
          ]}
        />
        {fazendaTravada && (
          <span style={{ fontSize: '11px', marginTop: '4px', color: 'hsl(var(--text-muted))' }}>
            Para mudar de fazenda, faça um romaneio do tipo Transferência.
          </span>
        )}
      </div>

      <div className="tauze-field-group">
        <label className="tauze-label">
          <Award size={14} /> Lote de Destino (Opcional)
        </label>
        <SearchableSelect
          value={formData.lote_id}
          onChange={(val: any) => {
            const selectedLote = lotes.find((l) => String(l.id) === String(val));
            setFormData({
              ...formData,
              lote_id: val,
              pasto_id: selectedLote?.pasto_id ? String(selectedLote.pasto_id) : formData.pasto_id,
            });
          }}
          disabled={!formData.fazenda_id || loadingLotes}
          options={[
            {
              value: '',
              label: !formData.fazenda_id
                ? 'Selecione a fazenda'
                : loadingLotes
                  ? 'Carregando lotes...'
                  : 'Sem lote definido',
            },
            ...lotes.map((l) => ({ value: String(l.id), label: l.nome })),
          ]}
        />
      </div>

      <div className="tauze-field-group">
        <label className="tauze-label">
          <MapPin size={14} /> Pasto (Opcional)
        </label>
        <SearchableSelect
          value={formData.pasto_id}
          onChange={(val: any) => setFormData({ ...formData, pasto_id: val })}
          disabled={!formData.fazenda_id || loadingPastos}
          options={[
            {
              value: '',
              label: !formData.fazenda_id
                ? 'Selecione a fazenda'
                : loadingPastos
                  ? 'Carregando pastos...'
                  : 'Sem pasto definido',
            },
            ...pastos.map((p) => ({
              value: String(p.id),
              label:
                String(p.id) !== String(pastoOriginalId ?? '') &&
                motivoPastoBloqueado(p, carenciaAdubacaoDias)
                  ? `${p.nome} (bloqueado)`
                  : p.nome,
            })),
          ]}
        />
        {motivoSelecionado && (
          <div
            role="alert"
            style={{
              display: 'flex',
              alignItems: 'flex-start',
              gap: 6,
              marginTop: 6,
              fontSize: 12,
              color: '#d97706',
            }}
          >
            <AlertTriangle size={14} aria-hidden="true" style={{ flexShrink: 0, marginTop: 1 }} />
            <span>
              O pasto &quot;{pastoSelecionado.nome}&quot; {motivoSelecionado} e não pode receber
              animais. Escolha outro pasto ou deixe em branco.
            </span>
          </div>
        )}
      </div>
    </div>
  );
};
