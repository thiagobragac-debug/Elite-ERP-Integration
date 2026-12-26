import { decimal } from '../../../utils/format';
import React, { useState } from 'react';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { supabase } from '../../../lib/supabase';
import { useTenantFarm } from '../../../contexts/TenantContext';
import { avisoDoBrinco, buscarAnimalPorBrinco } from '../../../lib/animalPorBrinco';
import { filtroDeEspecie, palavraDoPapel } from '../../../constants/especies';

type Dimensao = 'touro' | 'partida' | 'inseminador' | 'protocolo';
const DIMENSOES: Array<{ id: Dimensao; rotulo: string }> = [
  { id: 'touro', rotulo: 'Touro' },
  { id: 'partida', rotulo: 'Partida do sêmen' },
  { id: 'inseminador', rotulo: 'Inseminador' },
  { id: 'protocolo', rotulo: 'Protocolo' },
];

interface Grupo {
  grupo: string;
  coberturas: number;
  prenhas: number;
  vazias: number;
  sem_diagnostico: number;
  taxa_pct: number | null;
}

type RpcLoose = (
  n: string,
  a: Record<string, unknown>
) => PromiseLike<{ data: unknown; error: { message: string } | null }>;
const rpc = (n: string, a: Record<string, unknown>) => (supabase.rpc as unknown as RpcLoose)(n, a);

/**
 * REP-12: taxa de concepção por touro, partida de sêmen, inseminador ou protocolo (RPC reproducao_concepcao_por),
 * e o lançamento do exame andrológico do touro (RPC andrologico_registrar). Some se a função ainda não existir no banco.
 */
export const ConcepcaoPorPainel: React.FC<{
  fazendaId?: string | null;
  especieId?: string | null;
}> = ({ fazendaId, especieId }) => {
  const { activeTenantId } = useTenantFarm();
  const queryClient = useQueryClient();
  const [aberto, setAberto] = useState(false);
  const macho = palavraDoPapel('reprodutor', especieId);
  const [dim, setDim] = useState<Dimensao>('touro');
  const [exame, setExame] = useState({ brinco: '', data: '', resultado: 'APTO', vet: '' });
  const [salvando, setSalvando] = useState(false);

  const { data, error } = useQuery({
    queryKey: [
      'reproducao_concepcao_por',
      activeTenantId,
      fazendaId ?? null,
      dim,
      ...(especieId ? [especieId] : []),
    ],
    enabled: !!activeTenantId && aberto,
    staleTime: 60_000,
    queryFn: async () => {
      const { data: res, error: e } = await rpc('reproducao_concepcao_por', {
        p_dimensao: dim,
        p_fazenda_id: fazendaId ?? null,
        ...filtroDeEspecie(especieId),
      });
      if (e) {
        throw new Error(e.message);
      }
      return ((res as { grupos?: Grupo[] } | null)?.grupos ?? []) as Grupo[];
    },
  });

  const lancarExame = async () => {
    const brinco = exame.brinco.trim();
    if (!brinco || !exame.data) {
      toast.error(`Informe o brinco do ${macho} e a data do exame.`);
      return;
    }
    setSalvando(true);
    try {
      const touro = await buscarAnimalPorBrinco(brinco, {
        tenantId: activeTenantId as string,
        fazendaId,
        sexo: 'M',
      });
      if (touro.tipo !== 'achado') {
        toast.error(avisoDoBrinco(brinco, touro, 'Reprodutor') as string);
        return;
      }
      const { error: e2 } = await rpc('andrologico_registrar', {
        p_animal_id: touro.animal.id,
        p_data: exame.data,
        p_resultado: exame.resultado,
        p_veterinario: exame.vet || null,
      });
      if (e2) {
        toast.error(e2.message);
        return;
      }
      toast.success('Exame andrológico registrado.');
      setExame({ brinco: '', data: '', resultado: 'APTO', vet: '' });
      void queryClient.invalidateQueries({ queryKey: ['reproducao_concepcao_por'] });
    } finally {
      setSalvando(false);
    }
  };

  return (
    <div data-testid="concepcao-por-painel" style={{ margin: '0 0 14px' }}>
      <button type="button" className="secondary-btn" onClick={() => setAberto(!aberto)}>
        {aberto ? 'Ocultar' : `Concepção por ${macho}, partida, inseminador e protocolo`}
      </button>
      {aberto && (
        <div
          style={{
            marginTop: 10,
            border: '1px solid hsl(var(--border))',
            borderRadius: 10,
            padding: 12,
          }}
        >
          <div style={{ display: 'flex', gap: 6, flexWrap: 'wrap', marginBottom: 8 }}>
            {DIMENSOES.map((d) => (
              <button
                key={d.id}
                type="button"
                className={`tauze-tab-item ${dim === d.id ? 'active' : ''}`}
                onClick={() => setDim(d.id)}
              >
                {d.id === 'touro' ? macho.replace(/^./, (l) => l.toUpperCase()) : d.rotulo}
              </button>
            ))}
          </div>
          {error ? (
            <div style={{ fontSize: 12 }}>Indisponível no momento.</div>
          ) : !data || data.length === 0 ? (
            <div style={{ fontSize: 12 }}>Sem coberturas para mostrar.</div>
          ) : (
            <table className="tabela-quadro">
              <thead>
                <tr style={{ textAlign: 'left' }}>
                  <th>{DIMENSOES.find((d) => d.id === dim)?.rotulo}</th>
                  <th>Coberturas</th>
                  <th>Prenhas</th>
                  <th>Vazias</th>
                  <th>Sem toque</th>
                  <th>Concepção</th>
                </tr>
              </thead>
              <tbody>
                {data.map((g) => (
                  <tr key={g.grupo}>
                    <td>{g.grupo}</td>
                    <td>{g.coberturas}</td>
                    <td>{g.prenhas}</td>
                    <td>{g.vazias}</td>
                    <td>{g.sem_diagnostico}</td>
                    <td>{g.taxa_pct == null ? '—' : `${decimal(g.taxa_pct, 1)}%`}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          )}
          <div style={{ fontSize: 11, marginTop: 6 }}>
            Concepção = prenhas ÷ (prenhas + vazias); coberturas sem toque ficam fora da conta.
          </div>

          <div style={{ marginTop: 12, fontWeight: 800, fontSize: 13 }}>
            Exame andrológico do {macho}
          </div>
          <div style={{ display: 'flex', gap: 6, flexWrap: 'wrap', marginTop: 6 }}>
            <input
              className="tauze-input"
              placeholder={`Brinco do ${macho}`}
              value={exame.brinco}
              onChange={(e) => setExame({ ...exame, brinco: e.target.value })}
              style={{ maxWidth: 160 }}
            />
            <input
              className="tauze-input"
              type="date"
              aria-label="Data do exame"
              value={exame.data}
              onChange={(e) => setExame({ ...exame, data: e.target.value })}
              style={{ maxWidth: 160 }}
            />
            <select
              className="tauze-input"
              aria-label="Resultado do exame"
              value={exame.resultado}
              onChange={(e) => setExame({ ...exame, resultado: e.target.value })}
              style={{ maxWidth: 200 }}
            >
              <option value="APTO">Apto</option>
              <option value="APTO_COM_RESTRICAO">Apto com restrição</option>
              <option value="INAPTO">Inapto</option>
            </select>
            <input
              className="tauze-input"
              placeholder="Veterinário"
              value={exame.vet}
              onChange={(e) => setExame({ ...exame, vet: e.target.value })}
              style={{ maxWidth: 200 }}
            />
            <button
              type="button"
              className="primary-btn"
              disabled={salvando}
              onClick={() => void lancarExame()}
            >
              Registrar exame
            </button>
          </div>
          <div style={{ fontSize: 11, marginTop: 4 }}>
            Validade padrão de 12 meses. O formulário de IATF/Monta avisa quando o {macho} não tem
            exame válido.
          </div>
        </div>
      )}
    </div>
  );
};
