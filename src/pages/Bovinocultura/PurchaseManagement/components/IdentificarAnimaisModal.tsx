import { concordar } from '../../../../lib/concordar';
import React, { useEffect, useMemo, useState } from 'react';
import { Tag } from 'lucide-react';
import toast from 'react-hot-toast';
import { SidePanel } from '../../../../components/Layout/SidePanel';
import { supabase } from '../../../../lib/supabase';
import { casarComProvisorios, lerPlanilhaIdentificacao } from './planilhaIdentificacao';
import { numeroBr } from '../../../../utils/numeroDigitado';

interface AnimalProvisorio {
  id: string;
  brinco: string;
  sexo: string | null;
  peso_atual: number | null;
}

interface Linha {
  brinco: string;
  rfid: string;
  sexo: string;
  peso: string;
}

interface Props {
  isOpen: boolean;
  compra: {
    id: string;
    quantidade_cabecas?: number | null;
    fazenda_id?: string | null;
    fazenda_destino_id?: string | null;
  } | null;
  tenantId: string | null;
  onClose: () => void;
  onDone: () => void;
}

const ehProvisorio = (brinco: string) => brinco.toUpperCase().startsWith('COMPRA-');

/**
 * CPA-10: troca os brincos provisórios (COMPRA-xxxx-NNN) de uma compra pelos definitivos, em massa.
 * Passa-se pelo tronco: brinco, chip (opcional), sexo e peso; só as linhas com brinco são gravadas.
 */
export const IdentificarAnimaisModal: React.FC<Props> = ({
  isOpen,
  compra,
  tenantId,
  onClose,
  onDone,
}) => {
  const [animais, setAnimais] = useState<AnimalProvisorio[]>([]);
  const [total, setTotal] = useState(0);
  const [linhas, setLinhas] = useState<Record<string, Linha>>({});
  const [carregadoDe, setCarregadoDe] = useState<string | null>(null);
  const [salvando, setSalvando] = useState(false);

  useEffect(() => {
    if (!isOpen || !compra || !tenantId) {
      return;
    }
    let vivo = true;
    supabase
      .from('animais')
      .select('id, brinco, sexo, peso_atual')
      .eq('tenant_id', tenantId)
      .eq('lote_compra_id', compra.id)
      .is('deleted_at', null)
      .order('brinco', { ascending: true })
      .limit(1000)
      .then(({ data, error }) => {
        if (!vivo) {
          return;
        }
        setCarregadoDe(compra.id);
        if (error) {
          toast.error(`Não foi possível carregar os animais: ${error.message}`);
          return;
        }
        const todos = (data ?? []) as AnimalProvisorio[];
        setTotal(todos.length);
        const prov = todos.filter((a) => ehProvisorio(a.brinco));
        setAnimais(prov);
        setLinhas(
          Object.fromEntries(
            prov.map((a) => [
              a.id,
              {
                brinco: '',
                rfid: '',
                sexo: a.sexo ?? '',
                peso: a.peso_atual ? String(a.peso_atual).replace('.', ',') : '',
              },
            ])
          )
        );
      });
    return () => {
      vivo = false;
    };
  }, [isOpen, compra, tenantId]);

  const preenchidas = useMemo(
    () => animais.filter((a) => (linhas[a.id]?.brinco ?? '').trim() !== ''),
    [animais, linhas]
  );
  const identificados = total - animais.length;
  const carregando = !!compra && carregadoDe !== compra.id;

  const aplicarPlanilha = (texto: string) => {
    const lidas = lerPlanilhaIdentificacao(texto);
    if (lidas.length === 0) {
      toast.error('Nenhuma linha válida: use colunas brinco, chip, sexo e peso.');
      return;
    }
    const { casados, sobras } = casarComProvisorios(lidas, animais);
    setLinhas((prev) => {
      const novo = { ...prev };
      casados.forEach(({ animal, linha }) => {
        novo[animal.id] = {
          brinco: linha.brinco,
          rfid: linha.rfid,
          sexo: linha.sexo || prev[animal.id]?.sexo || '',
          peso: linha.peso || prev[animal.id]?.peso || '',
        };
      });
      return novo;
    });
    toast.success(
      concordar(
        `${casados.length} linha(s) aplicada(s)${sobras ? `; ${sobras} sem animal provisório para receber` : ''}. Confira e grave.`
      )
    );
  };

  const set = (id: string, campo: keyof Linha, valor: string) =>
    setLinhas((prev) => ({ ...prev, [id]: { ...prev[id], [campo]: valor } }));

  const salvar = async () => {
    if (!compra || !tenantId || preenchidas.length === 0) {
      return;
    }
    const vistos = new Set<string>();
    for (const a of preenchidas) {
      const b = linhas[a.id].brinco.trim().toLowerCase();
      if (b && vistos.has(b)) {
        toast.error(
          `O brinco "${linhas[a.id].brinco.trim()}" está repetido na lista. Cada animal precisa de um brinco diferente.`
        );
        return;
      }
      vistos.add(b);
    }
    setSalvando(true);
    try {
      // Aviso (não bloqueia): o brinco é único por fazenda, mas o mesmo número em outra fazenda do
      // tenant pode confundir relatórios que juntam as fazendas.
      try {
        const brincos = preenchidas.map((a) => linhas[a.id].brinco.trim()).filter(Boolean);
        const { data: outros } = await supabase
          .from('animais')
          .select('id, brinco, fazenda_id, fazendas(nome)')
          .eq('tenant_id', tenantId)
          .in('brinco', brincos)
          .is('deleted_at', null)
          .in('status', ['ATIVO', 'QUARENTENA', 'EM_EMBARQUE', 'EM_TRANSITO', 'A_CHEGAR'])
          .limit(20);
        const fazendaDaCompra = compra.fazenda_destino_id || compra.fazenda_id;
        const emOutra = ((outros as any[]) || []).filter(
          (o) =>
            !animais.some((a) => a.id === o.id) &&
            (!fazendaDaCompra || o.fazenda_id !== fazendaDaCompra)
        );
        if (emOutra.length > 0) {
          const lista = Array.from(
            new Set(emOutra.map((o) => `${o.brinco} (${o.fazendas?.nome || 'outra fazenda'})`))
          ).join(', ');
          toast(`Atenção: já existe animal com o mesmo brinco em outra fazenda: ${lista}.`, {
            icon: '⚠️',
            duration: 8000,
          });
        }
      } catch {
        // o aviso é opcional: falha de consulta não impede a gravação
      }
      const ruim = preenchidas.find(
        (a) => linhas[a.id].peso.trim() && !(numeroBr(linhas[a.id].peso) > 0)
      );
      if (ruim) {
        throw new Error(
          `Confira o peso do brinco ${linhas[ruim.id].brinco.trim()}: use só números.`
        );
      }
      const itens = preenchidas.map((a) => {
        const l = linhas[a.id];
        const peso = numeroBr(l.peso);
        return {
          animal_id: a.id,
          brinco: l.brinco.trim(),
          brinco_eletronico: l.rfid.trim() || null,
          sexo: l.sexo || null,
          peso: Number.isFinite(peso) && peso > 0 ? peso : null,
        };
      });
      const { data, error } = await supabase.rpc('rpc_identificar_animais_compra', {
        p_tenant_id: tenantId,
        p_lote_compra_id: compra.id,
        p_itens: itens,
      });
      if (error) {
        throw error;
      }
      const r = data as { identificados?: number; provisorios?: number } | null;
      toast.success(
        concordar(
          `${r?.identificados ?? itens.length} animal(is) identificado(s). Restam ${r?.provisorios ?? 0} com brinco provisório.`
        )
      );
      onDone();
      onClose();
    } catch (err) {
      const msg = (err as { message?: string } | null)?.message;
      const duplicado = /duplicate key|unique|já existe|ja existe/i.test(msg ?? '');
      toast.error(
        duplicado
          ? 'Algum brinco já está em uso por outro animal da fazenda. Confira os brincos e tente de novo.'
          : msg || 'Não foi possível identificar os animais.',
        { duration: 8000 }
      );
    } finally {
      setSalvando(false);
    }
  };

  if (!compra) {
    return null;
  }

  return (
    <SidePanel
      size="large"
      isOpen={isOpen}
      onClose={onClose}
      onCancel={onClose}
      onSubmit={salvar}
      title="Identificar animais da compra"
      subtitle={`${identificados} de ${total} identificados · ${animais.length} com brinco provisório`}
      icon={Tag}
      iconSubmit={Tag}
      submitLabel={concordar(`Gravar ${preenchidas.length} identificação(ões)`)}
      loading={salvando}
      submitDisabled={preenchidas.length === 0 || salvando}
    >
      {carregando ? (
        <p>Carregando animais...</p>
      ) : animais.length === 0 ? (
        <p>Todos os animais desta compra já estão com brinco definitivo.</p>
      ) : (
        <div style={{ overflowX: 'auto' }}>
          <p style={{ fontSize: 13, opacity: 0.8, marginBottom: 12 }}>
            Preencha só os animais que já passaram pelo tronco. O peso, se informado, vira a pesagem
            de identificação.
          </p>
          <div style={{ marginBottom: 12 }}>
            <label className="tauze-label">
              Importar planilha (CSV/TXT: brinco; chip; sexo; peso)
              <input
                type="file"
                accept=".csv,.txt,.tsv"
                className="tauze-input"
                onChange={(e) => {
                  const campo = e.target;
                  const arq = campo.files?.[0];
                  if (arq) {
                    void arq.text().then(aplicarPlanilha);
                  }
                  campo.value = '';
                }}
              />
            </label>
            <textarea
              className="tauze-input tauze-textarea"
              rows={2}
              aria-label="Colar linhas da planilha"
              placeholder="Ou cole aqui as linhas copiadas da planilha e saia do campo"
              onBlur={(e) => {
                if (e.target.value.trim()) {
                  aplicarPlanilha(e.target.value);
                  e.target.value = '';
                }
              }}
            />
          </div>
          <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: 13 }}>
            <thead>
              <tr style={{ textAlign: 'left', opacity: 0.7 }}>
                <th style={{ padding: '6px 8px' }}>Provisório</th>
                <th style={{ padding: '6px 8px' }}>Brinco definitivo</th>
                <th style={{ padding: '6px 8px' }}>Chip (RFID)</th>
                <th style={{ padding: '6px 8px' }}>Sexo</th>
                <th style={{ padding: '6px 8px' }}>Peso (kg)</th>
              </tr>
            </thead>
            <tbody>
              {animais.map((a) => (
                <tr key={a.id}>
                  <td style={{ padding: '4px 8px', whiteSpace: 'nowrap' }}>{a.brinco}</td>
                  <td style={{ padding: '4px 8px' }}>
                    <input
                      className="tauze-input"
                      aria-label={`Brinco definitivo de ${a.brinco}`}
                      value={linhas[a.id]?.brinco ?? ''}
                      onChange={(e) => set(a.id, 'brinco', e.target.value)}
                    />
                  </td>
                  <td style={{ padding: '4px 8px' }}>
                    <input
                      className="tauze-input"
                      inputMode="numeric"
                      aria-label={`Chip de ${a.brinco}`}
                      value={linhas[a.id]?.rfid ?? ''}
                      onChange={(e) => set(a.id, 'rfid', e.target.value)}
                    />
                  </td>
                  <td style={{ padding: '4px 8px' }}>
                    <select
                      className="tauze-input"
                      aria-label={`Sexo de ${a.brinco}`}
                      value={linhas[a.id]?.sexo ?? ''}
                      onChange={(e) => set(a.id, 'sexo', e.target.value)}
                    >
                      <option value="">—</option>
                      <option value="M">Macho</option>
                      <option value="F">Fêmea</option>
                    </select>
                  </td>
                  <td style={{ padding: '4px 8px' }}>
                    <input
                      className="tauze-input"
                      inputMode="decimal"
                      aria-label={`Peso de ${a.brinco}`}
                      value={linhas[a.id]?.peso ?? ''}
                      onChange={(e) => set(a.id, 'peso', e.target.value)}
                    />
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </SidePanel>
  );
};
