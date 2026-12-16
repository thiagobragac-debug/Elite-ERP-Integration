import React, { useState } from 'react';
import toast from 'react-hot-toast';
import { Check, History } from 'lucide-react';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { SearchableSelect } from '../../../components/Forms/SearchableSelect';
import { formatDateBR } from '../../../utils/date';
import {
  TIPOS_EVENTO_PNEU,
  usePneuEventos,
  type DadosEventoPneu,
  type Pneu,
  type TipoEventoPneu,
} from '../hooks/useFleetControls';

const brl = (v: number) =>
  Number(v).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

/** Regras por tipo: quais campos o evento pede (o servidor confere de novo). */
export const camposDoEvento = (tipo: TipoEventoPneu) => ({
  posicao: tipo === 'INSTALACAO' || tipo === 'RODIZIO' || tipo === 'TROCA_MAQUINA',
  medidor: tipo === 'INSTALACAO' || tipo === 'TROCA_MAQUINA',
  maquina: tipo === 'TROCA_MAQUINA',
  custo: tipo === 'RECAPAGEM',
  vida: tipo === 'RECAPAGEM',
});

/** Registra rodízio, troca de máquina, recapagem, retirada ou descarte e mostra o histórico do pneu. */
export const TireEventPanel: React.FC<{
  isOpen: boolean;
  pneu: Pneu;
  isSaving: boolean;
  maquinas: { value: string; label: string }[];
  onClose: () => void;
  onSubmit: (e: DadosEventoPneu) => void;
}> = ({ isOpen, pneu, isSaving, maquinas, onClose, onSubmit }) => {
  const [tipo, setTipo] = useState<TipoEventoPneu>(
    pneu.status === 'EM_USO' ? 'RODIZIO' : 'INSTALACAO'
  );
  const [data, setData] = useState('');
  const [posicao, setPosicao] = useState('');
  const [medidor, setMedidor] = useState('');
  const [destino, setDestino] = useState('');
  const [custo, setCusto] = useState('');
  const [vida, setVida] = useState('');
  const [obs, setObs] = useState('');
  const { data: eventos = [] } = usePneuEventos(pneu.id);
  const c = camposDoEvento(tipo);

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    if (c.posicao && !posicao.trim()) {
      toast.error('Informe a posição do pneu na máquina.');
      return;
    }
    if (c.medidor && medidor === '') {
      toast.error('Informe a leitura do horímetro/odômetro da máquina.');
      return;
    }
    if (c.maquina && !destino) {
      toast.error('Escolha a máquina de destino.');
      return;
    }
    if ((custo !== '' && Number(custo) < 0) || (medidor !== '' && Number(medidor) < 0)) {
      toast.error('Custo e leitura não podem ser negativos.');
      return;
    }
    onSubmit({
      pneu_id: pneu.id,
      tipo,
      data: data || null,
      medidor: medidor === '' ? null : Number(medidor),
      posicao: posicao.trim() || null,
      maquina_destino: c.maquina ? destino : null,
      custo: custo === '' ? null : Number(custo),
      vida_util: vida === '' ? null : Number(vida),
      observacao: obs.trim() || null,
    });
  };

  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={handleSubmit}
      title="Eventos do pneu"
      subtitle={`${pneu.numero_fogo ? `Fogo ${pneu.numero_fogo} · ` : ''}${pneu.maquina_nome}`}
      icon={History}
      loading={isSaving}
      submitLabel="Registrar evento"
      iconSubmit={Check}
    >
      <section className="tauze-form-section" style={{ marginBottom: 0 }}>
        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
            <label className="tauze-label">O que aconteceu</label>
            <SearchableSelect
              value={tipo}
              onChange={(v: any) => setTipo(v)}
              options={Object.entries(TIPOS_EVENTO_PNEU).map(([value, label]) => ({
                value,
                label,
              }))}
            />
          </div>
          {c.maquina && (
            <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
              <label className="tauze-label">Máquina de destino</label>
              <SearchableSelect
                value={destino}
                onChange={(v: any) => setDestino(v)}
                options={maquinas.filter((m) => m.value !== pneu.maquina_id)}
                placeholder="Selecione a máquina..."
              />
            </div>
          )}
          {c.posicao && (
            <div className="tauze-field-group">
              <label className="tauze-label">Nova posição</label>
              <input
                className="tauze-input"
                value={posicao}
                onChange={(e) => setPosicao(e.target.value)}
              />
            </div>
          )}
          {c.medidor && (
            <div className="tauze-field-group">
              <label className="tauze-label">Leitura da máquina na instalação</label>
              <input
                className="tauze-input"
                type="number"
                min="0"
                step="0.1"
                value={medidor}
                onChange={(e) => setMedidor(e.target.value)}
              />
            </div>
          )}
          {c.custo && (
            <div className="tauze-field-group">
              <label className="tauze-label">Custo da recapagem (R$)</label>
              <input
                className="tauze-input"
                type="number"
                min="0"
                step="0.01"
                value={custo}
                onChange={(e) => setCusto(e.target.value)}
              />
            </div>
          )}
          {c.vida && (
            <div className="tauze-field-group">
              <label className="tauze-label">Nova vida útil prevista</label>
              <input
                className="tauze-input"
                type="number"
                min="0"
                step="1"
                value={vida}
                onChange={(e) => setVida(e.target.value)}
              />
            </div>
          )}
          <div className="tauze-field-group">
            <label className="tauze-label">Data (em branco = hoje)</label>
            <input
              className="tauze-input"
              type="date"
              value={data}
              onChange={(e) => setData(e.target.value)}
            />
          </div>
          <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
            <label className="tauze-label">Observações</label>
            <textarea
              className="tauze-input tauze-textarea"
              rows={2}
              value={obs}
              onChange={(e) => setObs(e.target.value)}
            />
          </div>
        </div>
        <h4 className="tauze-label" style={{ marginTop: 16 }}>
          Histórico
        </h4>
        {eventos.length === 0 ? (
          <p style={{ fontSize: 13 }}>Nenhum evento registrado ainda.</p>
        ) : (
          <ul style={{ fontSize: 13, paddingLeft: 18, margin: 0 }}>
            {eventos.map((ev) => (
              <li key={ev.id}>
                {formatDateBR(ev.data)} · {TIPOS_EVENTO_PNEU[ev.tipo]}
                {ev.posicao ? ` · ${ev.posicao}` : ''}
                {ev.custo > 0 ? ` · ${brl(ev.custo)}` : ''}
              </li>
            ))}
          </ul>
        )}
      </section>
    </SidePanel>
  );
};
