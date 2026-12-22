import React, { useState } from 'react';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { Thermometer } from 'lucide-react';
import { supabase } from '../../../lib/supabase';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { foraDaFaixa } from './temperatura';

interface Deposito {
  id: string;
  nome: string;
  tenant_id: string;
  fazenda_id: string | null;
  temp_min?: number | null;
  temp_max?: number | null;
}

const num = (t: string) => (t.trim() === '' ? null : Number(t.replace(',', '.')));

/** EST-20: faixa permitida e leituras de temperatura de um depósito. */
export const TemperaturasModal: React.FC<{
  deposito: Deposito;
  podeEscrever: boolean;
  onClose: () => void;
}> = ({ deposito, podeEscrever, onClose }) => {
  const qc = useQueryClient();
  const [min, setMin] = useState(String(deposito.temp_min ?? ''));
  const [max, setMax] = useState(String(deposito.temp_max ?? ''));
  const [leitura, setLeitura] = useState('');
  const [obs, setObs] = useState('');

  const { data, error } = useQuery({
    queryKey: ['deposito_temperaturas', deposito.id],
    retry: false,
    queryFn: async () => {
      const r = await supabase
        .from('depositos_temperaturas' as any)
        .select('id, temperatura, lida_em, observacao')
        .eq('deposito_id', deposito.id)
        .order('lida_em', { ascending: false })
        .limit(60);
      if (r.error) {
        throw r.error;
      }
      return (r.data || []) as any[];
    },
  });

  // lotes em análise por leitura fora da faixa (vazio se o recurso não existe no banco)
  const { data: emAnalise = [] } = useQuery({
    queryKey: ['deposito_analise', deposito.id],
    retry: false,
    queryFn: async () => {
      const r = await supabase
        .from('estoque_lotes_analise' as any)
        .select('id, lote, temperatura, produtos(nome)')
        .eq('deposito_id', deposito.id)
        .is('liberado_em', null)
        .order('aberto_em');
      return (r.data || []) as any[];
    },
  });
  const [parecer, setParecer] = useState('');
  const liberar = useMutation({
    mutationFn: async () => {
      const r = await supabase.rpc('rpc_liberar_analise' as any, {
        p_ids: emAnalise.map((a) => a.id),
        p_parecer: parecer,
      });
      if (r.error) {
        throw r.error;
      }
    },
    onSuccess: () => {
      toast.success('Estoque liberado.');
      setParecer('');
      qc.invalidateQueries({ queryKey: ['deposito_analise', deposito.id] });
    },
    onError: (e: any) => toast.error(e.message),
  });

  const salvar = useMutation({
    mutationFn: async () => {
      const faixa = { temp_min: num(min), temp_max: num(max) };
      const temperatura = num(leitura);
      if (temperatura !== null && !Number.isFinite(temperatura)) {
        throw new Error('Temperatura inválida.');
      }
      const f = await supabase
        .from('depositos')
        .update(faixa as any)
        .eq('id', deposito.id)
        .eq('tenant_id', deposito.tenant_id);
      if (f.error) {
        throw f.error;
      }
      if (temperatura !== null) {
        const r = await supabase.from('depositos_temperaturas' as any).insert({
          tenant_id: deposito.tenant_id,
          fazenda_id: deposito.fazenda_id,
          deposito_id: deposito.id,
          temperatura,
          observacao: obs || null,
        } as any);
        if (r.error) {
          throw r.error;
        }
        if (foraDaFaixa(temperatura, faixa.temp_min, faixa.temp_max)) {
          toast.error(
            `Temperatura fora da faixa em ${deposito.nome}: separe os lotes até avaliar.`,
            { duration: 8000 }
          );
        }
      }
    },
    onSuccess: () => {
      toast.success('Salvo.');
      setLeitura('');
      setObs('');
      qc.invalidateQueries({ queryKey: ['deposito_analise', deposito.id] });
      qc.invalidateQueries({ queryKey: ['deposito_temperaturas', deposito.id] });
    },
    onError: (e: any) => toast.error(e.message),
  });

  return (
    <SidePanel
      isOpen
      icon={Thermometer}
      onClose={onClose}
      onSubmit={(e: React.FormEvent) => {
        e.preventDefault();
        if (podeEscrever) {
          salvar.mutate();
        }
      }}
      title={`Temperatura: ${deposito.nome}`}
      subtitle="Faixa permitida e leituras do depósito"
      loading={salvar.isPending}
      submitLabel="Salvar"
    >
      {error ? (
        <p role="alert">O registro de temperatura ainda não está disponível neste banco.</p>
      ) : (
        <>
          <div className="tauze-input-grid grid-col-3">
            <label className="tauze-label">
              Mínima (°C)
              <input className="tauze-input" value={min} onChange={(e) => setMin(e.target.value)} />
            </label>
            <label className="tauze-label">
              Máxima (°C)
              <input className="tauze-input" value={max} onChange={(e) => setMax(e.target.value)} />
            </label>
            <label className="tauze-label">
              Leitura agora (°C)
              <input
                className="tauze-input"
                value={leitura}
                onChange={(e) => setLeitura(e.target.value)}
              />
            </label>
          </div>
          <label className="tauze-label">
            Observação
            <input className="tauze-input" value={obs} onChange={(e) => setObs(e.target.value)} />
          </label>
          {emAnalise.length > 0 && (
            <div role="alert" className="tauze-alert warning">
              <strong>Em análise (não pode ser consumido):</strong>
              <ul>
                {emAnalise.map((a) => (
                  <li key={a.id}>
                    {a.produtos?.nome}
                    {a.lote ? ` · lote ${a.lote}` : ''} · leitura de {a.temperatura} °C
                  </li>
                ))}
              </ul>
              <label className="tauze-label">
                Parecer da avaliação
                <input
                  className="tauze-input"
                  value={parecer}
                  onChange={(e) => setParecer(e.target.value)}
                />
              </label>
              <button
                type="button"
                className="secondary-btn"
                disabled={liberar.isPending || parecer.trim().length < 10}
                onClick={() => liberar.mutate()}
              >
                Liberar para uso
              </button>
              <small> Exige permissão de aprovação no Estoque.</small>
            </div>
          )}
          <ul>
            {(data || []).map((l) => (
              <li key={l.id}>
                {new Date(l.lida_em).toLocaleString('pt-BR')} · {l.temperatura} °C
                {foraDaFaixa(Number(l.temperatura), num(min), num(max)) && (
                  <strong style={{ color: '#f43f5e' }}> · FORA DA FAIXA</strong>
                )}
                {l.observacao ? ` · ${l.observacao}` : ''}
              </li>
            ))}
          </ul>
        </>
      )}
    </SidePanel>
  );
};
