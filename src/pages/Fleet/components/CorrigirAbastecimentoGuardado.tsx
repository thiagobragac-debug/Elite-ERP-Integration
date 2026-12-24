import React, { useState } from 'react';
import toast from 'react-hot-toast';
import { Check, Fuel } from 'lucide-react';
import { CampoNumero } from '../../../components/Form/CampoNumero';
import { DateInput } from '../../../components/Form/DateInput';
import { SidePanel } from '../../../components/Layout/SidePanel';
import type { AbastecimentoGuardado } from '../utils/filasFrota';
import { motivoDaLeitura } from '../utils/leituraMedidor';

/** Corrige um abastecimento guardado no aparelho e recusado (data, leitura e litros por item) e reenvia com o mesmo id. */
export const CorrigirAbastecimentoGuardado: React.FC<{
  item: {
    registro: AbastecimentoGuardado;
    ultimoErro?: string | null;
    regra?: string | null;
  } | null;
  onClose: () => void;
  onSalvar: (registro: AbastecimentoGuardado) => Promise<void>;
}> = ({ item, onClose, onSalvar }) => {
  const p = item?.registro.payload;
  const [data, setData] = useState<string>(p?.data || '');
  const [medidor, setMedidor] = useState<string>(
    p?.valor_medidor != null ? String(p.valor_medidor) : ''
  );
  const [qtds, setQtds] = useState<string[]>(
    (p?.itens || []).map((i: any) => String(i.quantidade))
  );
  const [combustivelCerto, setCombustivelCerto] = useState(false);
  const [salvando, setSalvando] = useState(false);
  if (!item || !p) {
    return null;
  }
  const combustivelDiverge = item.regra === 'COMBUSTIVEL_DIVERGENTE';
  const enviar = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!data || qtds.some((q) => !(Number(q) > 0))) {
      toast.error('Informe a data e a quantidade (maior que zero) de cada item.');
      return;
    }
    if (combustivelDiverge && !combustivelCerto) {
      toast.error('Confirme o combustível, ou descarte este registro e lance de novo com o certo.');
      return;
    }
    setSalvando(true);
    try {
      const motivo = await motivoDaLeitura({
        maquinaId: p.maquina_id,
        data,
        leitura: medidor === '' ? null : Number(medidor),
      });
      await onSalvar({
        ...item.registro,
        payload: {
          ...p,
          data,
          valor_medidor: medidor === '' ? null : medidor,
          leitura_motivo: motivo ?? null,
          ...(combustivelCerto ? { confirmar_combustivel: true } : {}),
          itens: (p.itens || []).map((i: any, n: number) => ({
            ...i,
            quantidade: Number(qtds[n]),
          })),
        },
      });
    } catch (err: any) {
      toast.error(`Não foi enviado: ${err?.message || 'sem conexão'}`);
    } finally {
      setSalvando(false);
    }
  };
  return (
    <SidePanel
      isOpen
      onClose={onClose}
      onSubmit={enviar}
      title="Corrigir abastecimento guardado"
      subtitle={item.registro.maquina_nome}
      icon={Fuel}
      loading={salvando}
      submitLabel="Corrigir e reenviar"
      iconSubmit={Check}
    >
      <section className="tauze-form-section" style={{ marginBottom: 0 }}>
        {item.ultimoErro && (
          <div
            style={{ color: '#b91c1c', fontWeight: 600, fontSize: '13px', marginBottom: '12px' }}
          >
            Motivo da recusa: {item.ultimoErro}
          </div>
        )}
        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group">
            <label className="tauze-label">Data</label>
            <DateInput value={data} onChange={(e) => setData(e.target.value)} />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Leitura do medidor</label>
            <CampoNumero
              casas={1}
              className="tauze-input"
              min="0"
              value={medidor}
              onChange={(e) => setMedidor(e.target.value)}
            />
          </div>
          {qtds.map((q, n) => (
            <div className="tauze-field-group" key={n}>
              <label className="tauze-label">Quantidade (item {n + 1})</label>
              <CampoNumero
                casas={2}
                className="tauze-input"
                min="0"
                value={q}
                onChange={(e) => setQtds((l) => l.map((x, i) => (i === n ? e.target.value : x)))}
              />
            </div>
          ))}
          {combustivelDiverge && (
            <label style={{ gridColumn: '1 / -1', display: 'flex', gap: 10, alignItems: 'center' }}>
              <input
                type="checkbox"
                checked={combustivelCerto}
                onChange={(e) => setCombustivelCerto(e.target.checked)}
              />
              O combustível lançado está certo
            </label>
          )}
        </div>
      </section>
    </SidePanel>
  );
};
