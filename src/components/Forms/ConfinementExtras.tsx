import React, { useEffect, useState } from 'react';
import { Plus, Trash2 } from 'lucide-react';
import { supabase } from '../../lib/supabase';
import { lerTudo } from '../../utils/supabasePaging';
import { CampoNumero } from '../Form/CampoNumero';

interface Curral {
  id: string;
  nome: string;
  capacidade: number | null;
  area_m2: number | null;
  cocho_m: number | null;
}

export interface EtapaDieta {
  dieta_id: string;
  do_dia: string;
  ate_dia: string;
}

/** CONF-04: peso médio de entrada a partir das pesagens do lote (≤ 15 dias antes da entrada). */
export interface PesoEntradaLote {
  media: number | null;
  pesados: number;
  total: number;
}

export const JANELA_PESAGEM_DIAS = 15;

const somaDias = (iso: string, dias: number) => {
  const d = new Date(`${iso}T00:00:00`);
  d.setDate(d.getDate() + dias);
  const p = (n: number) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}`;
};

export async function buscarPesoEntradaDoLote(
  tenantId: string,
  loteId: string,
  dataEntrada: string
): Promise<PesoEntradaLote> {
  const { data: animais } = await lerTudo<{ id: string }>(
    supabase
      .from('animais')
      .select('id')
      .eq('tenant_id', tenantId)
      .eq('lote_id', loteId)
      .in('status', ['ATIVO', 'QUARENTENA'])
      .is('deleted_at', null)
      .order('id')
  );
  const ids = (animais ?? []).map((a: { id: string }) => a.id);
  if (ids.length === 0) {
    return { media: null, pesados: 0, total: 0 };
  }
  const ultimo = new Map<string, { data: string; peso: number }>();
  for (let i = 0; i < ids.length; i += 200) {
    const { data } = await supabase
      .from('pesagens')
      .select('animal_id, peso, data_pesagem')
      .eq('tenant_id', tenantId)
      .in('animal_id', ids.slice(i, i + 200))
      .is('deleted_at', null)
      .gte('data_pesagem', somaDias(dataEntrada, -JANELA_PESAGEM_DIAS))
      .lte('data_pesagem', dataEntrada);
    (data ?? []).forEach((p: { animal_id: string; peso: number; data_pesagem: string }) => {
      const atual = ultimo.get(p.animal_id);
      if (Number(p.peso) > 0 && (!atual || p.data_pesagem > atual.data)) {
        ultimo.set(p.animal_id, { data: p.data_pesagem, peso: Number(p.peso) });
      }
    });
  }
  const pesos = [...ultimo.values()].map((x) => x.peso);
  return {
    media: pesos.length
      ? Math.round((pesos.reduce((a, b) => a + b, 0) / pesos.length) * 10) / 10
      : null,
    pesados: pesos.length,
    total: ids.length,
  };
}

/** Peso digitado que se afasta mais de 5% da média pesada merece um aviso (não bloqueia). */
export const divergePesoEntrada = (digitado: number, media: number | null): boolean =>
  !!media && digitado > 0 && Math.abs(digitado - media) / media > 0.05;

interface CurralSelectProps {
  tenantId: string | null;
  fazendaId: string | null;
  value: string;
  onChange: (curral: Curral | null) => void;
}

/** Escolha do curral cadastrado (estrutura fixa); vazio = curral novo pelo nome. */
export const CurralSelect: React.FC<CurralSelectProps> = ({
  tenantId,
  fazendaId,
  value,
  onChange,
}) => {
  const [currais, setCurrais] = useState<Curral[]>([]);

  useEffect(() => {
    if (!tenantId) {
      return;
    }
    let vivo = true;
    let q = supabase
      .from('currais')
      .select('id, nome, capacidade, area_m2, cocho_m')
      .eq('tenant_id', tenantId)
      .eq('status', 'ativo')
      .is('deleted_at', null)
      .order('nome', { ascending: true });
    if (fazendaId) {
      q = q.eq('fazenda_id', fazendaId);
    }
    q.then(({ data }) => {
      if (vivo) {
        setCurrais((data as Curral[]) ?? []);
      }
    });
    return () => {
      vivo = false;
    };
  }, [tenantId, fazendaId]);

  const sel = currais.find((c) => c.id === value);
  return (
    <>
      <select
        className="tauze-input"
        aria-label="Curral cadastrado"
        value={value}
        onChange={(e) => onChange(currais.find((c) => c.id === e.target.value) ?? null)}
      >
        <option value="">Novo curral (digite o nome abaixo)</option>
        {currais.map((c) => (
          <option key={c.id} value={c.id}>
            {c.nome}
            {c.capacidade ? ` · capacidade ${c.capacidade}` : ''}
          </option>
        ))}
      </select>
      {sel &&
        sel.capacidade &&
        ((sel.area_m2 && sel.area_m2 / sel.capacidade < 10) ||
          (sel.cocho_m && (sel.cocho_m * 100) / sel.capacidade < 40)) && (
          <p role="alert" style={{ fontSize: 12, color: '#b45309', margin: '4px 0 0' }}>
            Curral apertado na lotação máxima: a referência é de pelo menos 10 m² e 40 cm de cocho
            por cabeça.
          </p>
        )}
      {sel && (sel.area_m2 || sel.cocho_m) && (
        <small style={{ opacity: 0.75 }}>
          {sel.area_m2 && sel.capacidade
            ? `${(sel.area_m2 / sel.capacidade).toLocaleString('pt-BR', { maximumFractionDigits: 1 })} m²/cab`
            : ''}
          {sel.cocho_m && sel.capacidade
            ? ` · ${((sel.cocho_m * 100) / sel.capacidade).toLocaleString('pt-BR', { maximumFractionDigits: 0 })} cm de cocho/cab`
            : ''}
        </small>
      )}
    </>
  );
};

interface PlanoProps {
  etapas: EtapaDieta[];
  dietas: { id: string; nome: string }[];
  onChange: (etapas: EtapaDieta[]) => void;
}

/** CONF-05: plano de dietas do ciclo (dieta, do dia, até o dia), opcional. */
export const PlanoDietasEditor: React.FC<PlanoProps> = ({ etapas, dietas, onChange }) => {
  const atualiza = (i: number, campo: keyof EtapaDieta, valor: string) =>
    onChange(etapas.map((e, k) => (k === i ? { ...e, [campo]: valor } : e)));
  return (
    <div>
      {etapas.map((e, i) => (
        // as etapas não têm identidade própria; a posição na lista é a chave estável aqui
        // eslint-disable-next-line react/no-array-index-key
        <div key={i} style={{ display: 'flex', gap: 8, marginBottom: 8, alignItems: 'center' }}>
          <select
            className="tauze-input"
            aria-label={`Dieta da etapa ${i + 1}`}
            value={e.dieta_id}
            onChange={(ev) => atualiza(i, 'dieta_id', ev.target.value)}
          >
            <option value="">Dieta...</option>
            {dietas.map((d) => (
              <option key={d.id} value={d.id}>
                {d.nome}
              </option>
            ))}
          </select>
          <CampoNumero
            casas={0}
            className="tauze-input"
            min={1}
            style={{ width: 90 }}
            aria-label={`Do dia (etapa ${i + 1})`}
            placeholder="Do dia"
            value={e.do_dia}
            onChange={(ev) => atualiza(i, 'do_dia', ev.target.value)}
          />
          <CampoNumero
            casas={0}
            className="tauze-input"
            min={1}
            style={{ width: 90 }}
            aria-label={`Até o dia (etapa ${i + 1})`}
            placeholder="Até o dia"
            value={e.ate_dia}
            onChange={(ev) => atualiza(i, 'ate_dia', ev.target.value)}
          />
          <button
            type="button"
            className="action-dot delete"
            title="Remover etapa"
            onClick={() => onChange(etapas.filter((_, k) => k !== i))}
          >
            <Trash2 size={16} />
          </button>
        </div>
      ))}
      <button
        type="button"
        className="glass-btn secondary"
        onClick={() =>
          onChange([
            ...etapas,
            {
              dieta_id: '',
              do_dia: etapas.length
                ? String((Number(etapas[etapas.length - 1].ate_dia) || 0) + 1)
                : '1',
              ate_dia: '',
            },
          ])
        }
      >
        <Plus size={14} /> Adicionar etapa
      </button>
    </div>
  );
};

/** Converte as etapas da tela no formato do servidor; devolve null quando não há etapa preenchida. */
export const planoParaServidor = (etapas: EtapaDieta[] | undefined) => {
  const ok = (etapas ?? []).filter((e) => e.dieta_id && Number(e.do_dia) >= 1);
  return ok.length
    ? ok.map((e) => ({
        dieta_id: e.dieta_id,
        do_dia: Number(e.do_dia),
        ate_dia: e.ate_dia ? Number(e.ate_dia) : null,
      }))
    : null;
};

/** Dieta prevista no plano para o dia do ciclo (1 = data de início). */
export const dietaDoPlanoNoDia = (
  plano: { dieta_id: string; do_dia: number; ate_dia: number | null }[] | null | undefined,
  dia: number
): string | null =>
  (plano ?? []).find((e) => dia >= e.do_dia && (e.ate_dia == null || dia <= e.ate_dia))?.dieta_id ??
  null;

/** CONF-04: área e cocho do curral (estrutura fixa), salvos direto no cadastro do curral. */
export const CurralEstrutura: React.FC<{ curralId: string }> = ({ curralId }) => {
  const [carregadoDe, setCarregadoDe] = useState('');
  const [area, setArea] = useState('');
  const [cocho, setCocho] = useState('');
  const [salvando, setSalvando] = useState(false);
  const [msg, setMsg] = useState('');

  useEffect(() => {
    let vivo = true;
    supabase
      .from('currais')
      .select('area_m2, cocho_m')
      .eq('id', curralId)
      .maybeSingle()
      .then(({ data }) => {
        if (!vivo) {
          return;
        }
        setArea(data?.area_m2 != null ? String(data.area_m2) : '');
        setCocho(data?.cocho_m != null ? String(data.cocho_m) : '');
        setMsg('');
        setCarregadoDe(curralId);
      });
    return () => {
      vivo = false;
    };
  }, [curralId]);

  if (carregadoDe !== curralId) {
    return null;
  }
  const num = (s: string) => (s.trim() === '' ? null : Number(s.replace(',', '.')));
  const salvar = async () => {
    const a = num(area);
    const c = num(cocho);
    if ((a !== null && !(a > 0)) || (c !== null && !(c > 0))) {
      setMsg('Informe valores maiores que zero (ou deixe em branco).');
      return;
    }
    setSalvando(true);
    const { error } = await supabase
      .from('currais')
      .update({ area_m2: a, cocho_m: c, updated_at: new Date().toISOString() })
      .eq('id', curralId);
    setSalvando(false);
    setMsg(error ? 'Não foi possível salvar a estrutura do curral.' : 'Estrutura salva.');
  };
  return (
    <div style={{ display: 'flex', gap: 8, alignItems: 'flex-end', flexWrap: 'wrap' }}>
      <label className="tauze-label" style={{ flex: 1, minWidth: 120 }}>
        Área do curral (m²)
        <CampoNumero
          className="tauze-input"
          min={1}
          value={area}
          onChange={(e) => setArea(e.target.value)}
        />
      </label>
      <label className="tauze-label" style={{ flex: 1, minWidth: 120 }}>
        Cocho linear (m)
        <CampoNumero
          className="tauze-input"
          min={1}
          value={cocho}
          onChange={(e) => setCocho(e.target.value)}
        />
      </label>
      <button type="button" className="glass-btn secondary" disabled={salvando} onClick={salvar}>
        Salvar estrutura
      </button>
      {msg && <small role="status">{msg}</small>}
    </div>
  );
};
