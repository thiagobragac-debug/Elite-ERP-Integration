import { concordar } from '../../../lib/concordar';
import React, { useMemo, useState } from 'react';
import { AlertTriangle, Calendar, ShieldAlert, ShieldCheck } from 'lucide-react';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { supabase } from '../../../lib/supabase';
import { getTodayStr } from '../../../utils/date';
import { statusDoAnimal } from '../../../utils/animalUtils';
import { DIAS_QUARENTENA_PADRAO, somarDias } from '../../../utils/quarentena';

export type AcaoQuarentena = 'COLOCAR' | 'LIBERAR';

interface QuarentenaModalProps {
  isOpen: boolean;
  onClose: () => void;
  acao: AcaoQuarentena;
  animals: { id: string; brinco?: string; status?: string }[];
  activeTenantId: string;
  onSuccess: (alterados: number, acao: AcaoQuarentena) => void;
}

/** Coloca animais ativos em quarentena (com prazo) ou libera quem está nela, sempre com motivo. */
export const QuarentenaModal: React.FC<QuarentenaModalProps> = ({
  isOpen,
  onClose,
  acao,
  animals,
  activeTenantId,
  onSuccess,
}) => {
  const [ate, setAte] = useState('');
  const [motivo, setMotivo] = useState('');
  const [salvando, setSalvando] = useState(false);
  const [erro, setErro] = useState<string | null>(null);

  // Reabre limpo a cada abertura (ajuste de estado durante a renderização, sem efeito)
  const [abertoAntes, setAbertoAntes] = useState(false);
  if (abertoAntes !== isOpen) {
    setAbertoAntes(isOpen);
    if (isOpen) {
      setAte(somarDias(getTodayStr(), DIAS_QUARENTENA_PADRAO));
      setMotivo('');
      setErro(null);
    }
  }

  const colocar = acao === 'COLOCAR';
  const elegiveis = useMemo(
    () => animals.filter((a) => statusDoAnimal(a.status) === (colocar ? 'ATIVO' : 'QUARENTENA')),
    [animals, colocar]
  );
  const ignorados = animals.length - elegiveis.length;
  const dataInvalida = colocar && (!ate || ate <= getTodayStr());
  const bloqueado = elegiveis.length === 0 || dataInvalida || motivo.trim().length < 5;

  const handleSubmit = async (e?: React.FormEvent) => {
    e?.preventDefault();
    if (bloqueado || salvando) {
      return;
    }
    setSalvando(true);
    setErro(null);
    try {
      const base = {
        p_tenant_id: activeTenantId,
        p_animal_ids: elegiveis.map((a) => a.id),
        p_motivo: motivo.trim(),
      };
      const { data, error } = colocar
        ? await supabase.rpc('rpc_definir_quarentena', { ...base, p_ate: ate })
        : await supabase.rpc('rpc_liberar_quarentena', base);
      if (error) {
        throw error;
      }
      onSuccess(
        Number((data as { alterados?: number } | null)?.alterados ?? elegiveis.length),
        acao
      );
    } catch (err: any) {
      setErro(err?.message || 'Não foi possível salvar.');
    } finally {
      setSalvando(false);
    }
  };

  const Icone = colocar ? ShieldAlert : ShieldCheck;

  return (
    <SidePanel
      size="medium"
      isOpen={isOpen}
      onClose={onClose}
      onCancel={onClose}
      onSubmit={handleSubmit}
      title={colocar ? 'Colocar em quarentena' : 'Liberar da quarentena'}
      subtitle={concordar(`${elegiveis.length} animal(is)`)}
      icon={Icone}
      iconSubmit={Icone}
      submitLabel={colocar ? 'Colocar em quarentena' : 'Liberar animais'}
      loading={salvando}
      submitDisabled={bloqueado}
    >
      <div style={{ display: 'flex', flexDirection: 'column', gap: '20px' }}>
        {colocar && (
          <div className="tauze-field-group">
            <label className="tauze-label" htmlFor="quarentena-ate">
              <Calendar size={14} /> Quarentena até *
            </label>
            <input
              id="quarentena-ate"
              type="date"
              className="tauze-input"
              value={ate}
              min={somarDias(getTodayStr(), 1)}
              onChange={(e) => setAte(e.target.value)}
            />
            <span style={{ fontSize: '12px', color: 'hsl(var(--text-muted))', marginTop: '6px' }}>
              {dataInvalida
                ? 'Informe uma data a partir de amanhã.'
                : 'Nesse dia o animal volta a ativo sozinho. Até lá não muda de lote nem embarca, mas recebe trato e manejo.'}
            </span>
          </div>
        )}

        <div className="tauze-field-group">
          <label className="tauze-label" htmlFor="quarentena-motivo">
            Motivo *
          </label>
          <textarea
            id="quarentena-motivo"
            className="tauze-input"
            rows={3}
            maxLength={300}
            placeholder={
              colocar
                ? 'Ex: suspeita de tuberculose, aguardando exame'
                : 'Ex: exame negativo, liberado pelo veterinário'
            }
            value={motivo}
            onChange={(e) => setMotivo(e.target.value)}
          />
        </div>

        <div
          style={{
            padding: '12px 14px',
            borderRadius: '10px',
            background: 'hsl(var(--bg-main))',
            border: '1px solid hsl(var(--border))',
            fontSize: '12px',
            lineHeight: 1.6,
          }}
        >
          <b>{concordar(`${elegiveis.length} animal(is)`)}</b>
          {elegiveis.length > 0
            ? `: ${elegiveis
                .slice(0, 8)
                .map((a) => `#${a.brinco ?? '—'}`)
                .join(', ')}${elegiveis.length > 8 ? '…' : ''}`
            : colocar
              ? ' ativo na seleção.'
              : ' em quarentena na seleção.'}
          {ignorados > 0 && (
            <div style={{ color: '#b45309', marginTop: '6px', display: 'flex', gap: '6px' }}>
              <AlertTriangle size={14} style={{ flexShrink: 0, marginTop: '2px' }} />
              {concordar(
                `${ignorados} selecionado(s) não ${colocar ? 'estão ativos' : 'estão em quarentena'} e ficam de fora.`
              )}
            </div>
          )}
        </div>

        {erro && (
          <div role="alert" style={{ color: '#ef4444', fontSize: '13px', fontWeight: 600 }}>
            {erro}
          </div>
        )}
      </div>
    </SidePanel>
  );
};
