import { concordar } from '../../../lib/concordar';
import React, { useMemo, useState } from 'react';
import { Scale } from 'lucide-react';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { supabase } from '../../../lib/supabase';
import {
  chamarRpcOuGuardar,
  novaChave,
  type DesmamaPayload,
} from '../../../lib/offlineJobHandlers';
import { useFarmFilter } from '../../../hooks/useFarmFilter';
import { useConfirm } from '../../../contexts/ConfirmContext';
import { fetchAllRows } from '../../../utils/supabasePaging';
import { formatDateBR, getTodayStr } from '../../../utils/date';
import { addDaysISO } from '../../../utils/zootecnia';
import { diasEntre } from '../../../utils/estacaoMonta';
import { pesoDesmamaAjustado } from '../../../utils/desmama';
import { regrasDoAnimal, soDaEspecie, palavraDoPapel } from '../../../constants/especies';
import { numero } from './estacao/tipos';
import './estacao/Estacao.css';
import { numeroBr } from '../../../utils/numeroDigitado';

/** Desmama já lançada que se quer acertar: abre só esse bezerro, com a data e o peso gravados. */
export interface DesmamaParaCorrigir {
  id: string;
  fazendaId: string;
  data: string;
  /** Primeira desmama deste animal, aberta pelo nome: muda só os títulos. */
  nome?: string;
}

interface Bezerro {
  id: string;
  brinco: string;
  nome: string | null;
  sexo: string | null;
  especie_id: string | null;
  data_nascimento: string;
  mae_brinco: string | null;
  mae_id: string | null;
  peso_inicial: number | null;
  lote_id: string | null;
  data_desmama: string | null;
  peso_desmama: number | null;
}

interface Linha {
  marcado: boolean;
  peso: string;
}

/** Mais velho que isto não é mais bezerro de desmama: fica fora da lista. */
const IDADE_MAXIMA_LISTA = 450;
const SEM_LOTE = '__sem_lote__';

interface Props {
  isOpen: boolean;
  onClose: () => void;
  corrigir?: DesmamaParaCorrigir | null;
}

export const DesmamaModal: React.FC<Props> = ({ isOpen, onClose, corrigir }) => {
  const { activeTenantId, activeFarmId: fazendaAberta, especieId } = useFarmFilter();
  const regraDaTela = regrasDoAnimal(especieId);
  const ajusteDias = regraDaTela?.desmamaAjusteDias ?? 205;
  const cria = palavraDoPapel('cria_macho', especieId);
  const crias = palavraDoPapel('cria_macho', especieId, true);
  const Cria = cria.charAt(0).toUpperCase() + cria.slice(1);
  const Crias = crias.charAt(0).toUpperCase() + crias.slice(1);
  const activeFarmId = corrigir?.fazendaId ?? fazendaAberta;
  const { confirm } = useConfirm();
  const queryClient = useQueryClient();
  const hoje = getTodayStr();
  // cavalo é conhecido pelo nome, e o peso ajustado a tantos dias é conta de criação de corte
  const peloNome = (b: Bezerro) => !!regrasDoAnimal(b.especie_id)?.identificaPeloNome;
  const nomeDe = (b: Bezerro) => (peloNome(b) && b.nome?.trim()) || b.brinco;

  const [data, setData] = useState(corrigir?.data ?? hoje);
  const [loteId, setLoteId] = useState('');
  const [destinoId, setDestinoId] = useState('');
  const [linhas, setLinhas] = useState<Record<string, Linha>>({});

  const { data: lotes = [] } = useQuery<{ id: string; nome: string }[]>({
    queryKey: ['desmama_lotes', activeTenantId, activeFarmId, ...(especieId ? [especieId] : [])],
    enabled: isOpen && !!activeFarmId,
    queryFn: async () => {
      const { data: rows, error } = await soDaEspecie(
        supabase
          .from('lotes')
          .select('id, nome, status')
          .eq('tenant_id', activeTenantId as string)
          .eq('fazenda_id', activeFarmId as string)
          .is('deleted_at', null),
        especieId
      ).order('nome');
      if (error) {
        throw error;
      }
      return (rows ?? []).filter((l) => l.status === 'ATIVO' || !l.status);
    },
  });

  const {
    data: bezerros = [],
    isFetching,
    error: erroLista,
  } = useQuery<Bezerro[]>({
    queryKey: [
      'desmama_bezerros',
      activeTenantId,
      activeFarmId,
      corrigir?.id ?? loteId,
      hoje,
      ...(especieId ? [especieId] : []),
    ],
    enabled: isOpen && !!activeFarmId && (!!corrigir || !!loteId),
    queryFn: () =>
      fetchAllRows<Bezerro>((de, ate) => {
        const q = supabase
          .from('animais')
          .select(
            'id, brinco, nome, sexo, especie_id, data_nascimento, mae_brinco, mae_id, peso_inicial, lote_id, data_desmama, peso_desmama'
          )
          .eq('tenant_id', activeTenantId as string)
          .eq('fazenda_id', activeFarmId as string)
          .in('status', ['ATIVO', 'QUARENTENA'])
          .is('deleted_at', null);
        if (corrigir) {
          return q.eq('id', corrigir.id).order('id').range(de, ate);
        }
        const doLote = soDaEspecie(q, especieId).gte(
          'data_nascimento',
          addDaysISO(hoje, -IDADE_MAXIMA_LISTA) ?? hoje
        );
        return (loteId === SEM_LOTE ? doLote.is('lote_id', null) : doLote.eq('lote_id', loteId))
          .order('brinco')
          .order('id')
          .range(de, ate);
      }),
  });

  const comAjuste = bezerros.some((b) => !peloNome(b));
  // mãe ligada pelo cadastro vale mais que o brinco digitado
  const idsDasMaes = [...new Set(bezerros.flatMap((b) => (b.mae_id ? [b.mae_id] : [])))].sort();
  const { data: maes = {} } = useQuery<Record<string, string>>({
    queryKey: ['desmama_bezerros', 'maes', activeTenantId, idsDasMaes],
    enabled: isOpen && idsDasMaes.length > 0,
    queryFn: async () => {
      const nomes: Record<string, string> = {};
      for (let i = 0; i < idsDasMaes.length; i += 200) {
        const { data: rows, error } = await supabase
          .from('animais')
          .select('id, brinco, nome, especie_id')
          .eq('tenant_id', activeTenantId as string)
          .in('id', idsDasMaes.slice(i, i + 200));
        if (error) {
          throw error;
        }
        for (const a of rows ?? []) {
          nomes[a.id] =
            (regrasDoAnimal(a.especie_id)?.identificaPeloNome && a.nome?.trim()) || a.brinco;
        }
      }
      return nomes;
    },
  });

  // Por padrão entra quem está na idade e ainda não foi desmamado; o resto o usuário marca se quiser.
  const linhaDe = (b: Bezerro): Linha => {
    if (corrigir) {
      const gravado = b.peso_desmama ? numero(b.peso_desmama, 3) : '';
      return linhas[b.id] ?? { marcado: true, peso: gravado };
    }
    const idade = diasEntre(b.data_nascimento, data || hoje);
    // Fora da idade da espécie o servidor pede confirmação (registrar_desmama).
    const regra = regrasDoAnimal(b.especie_id);
    return (
      linhas[b.id] ?? {
        marcado:
          !b.data_desmama &&
          !!regra &&
          idade >= regra.desmamaMinDias &&
          idade <= regra.desmamaMaxDias,
        peso: '',
      }
    );
  };
  const upd = (b: Bezerro, patch: Partial<Linha>) =>
    setLinhas((prev) => ({ ...prev, [b.id]: { ...linhaDe(b), ...patch } }));

  const selecionados = bezerros.filter((b) => linhaDe(b).marcado);
  const semPeso = selecionados.filter((b) => !linhaDe(b).peso.trim()).length;
  const resumo = useMemo(() => {
    const ajustados = selecionados
      .filter((b) => !peloNome(b))
      .map((b) =>
        pesoDesmamaAjustado(
          numeroBr(linhaDe(b).peso),
          diasEntre(b.data_nascimento, data || hoje),
          b.peso_inicial,
          b.especie_id
        )
      )
      .filter((v): v is { kg: number; estimado: boolean } => v !== null);
    return ajustados.length ? ajustados.reduce((t, v) => t + v.kg, 0) / ajustados.length : null;
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [bezerros, linhas, data]);

  const fechar = () => {
    setLinhas({});
    setLoteId('');
    setDestinoId('');
    setData(hoje);
    onClose();
  };

  const salvar = useMutation({
    mutationFn: async () => {
      if (selecionados.length === 0) {
        throw new Error(`Marque ao menos um ${cria}.`);
      }
      const ilegivel = selecionados.find(
        (b) => linhaDe(b).peso.trim() && !(numeroBr(linhaDe(b).peso) > 0)
      );
      if (ilegivel) {
        throw new Error(`Confira o peso do ${cria} ${nomeDe(ilegivel) ?? ''}: use só números.`);
      }
      // Sem sinal a desmama fica guardada no aparelho e sobe sozinha (mesma chave: não duplica).
      const chamar = (forcar: boolean) => {
        const itens = selecionados.map((b) => ({
          animal_id: b.id,
          peso: linhaDe(b).peso.trim() ? String(numeroBr(linhaDe(b).peso)) : null,
        }));
        const chave = novaChave();
        const payload: DesmamaPayload = {
          chave,
          tenantId: activeTenantId as string,
          fazendaId: activeFarmId as string,
          data,
          itens,
          loteDestinoId: destinoId || null,
          forcar,
        };
        return chamarRpcOuGuardar({
          kind: 'desmamar_bezerros',
          nome: 'registrar_desmama_idem',
          original: 'registrar_desmama',
          params: {
            p_tenant_id: activeTenantId,
            p_fazenda_id: activeFarmId,
            p_data: data,
            p_itens: itens,
            p_lote_destino_id: destinoId || null,
            p_forcar: forcar,
          },
          ctx: {
            tenantId: activeTenantId as string,
            chave,
            label: concordar(`Desmama · ${selecionados.length} ${cria}(s) · ${formatDateBR(data)}`),
            payload,
          },
        });
      };
      let resp = await chamar(false);
      if (!resp.queued && resp.error?.message?.startsWith('DESMAMA_CONFIRMAR:')) {
        const { error } = resp;
        const regra = regrasDoAnimal(selecionados[0]?.especie_id);
        const faixa = regra ? ` (${regra.desmamaMinDias} a ${regra.desmamaMaxDias} dias)` : '';
        const ok = await confirm({
          title: `Confirmar a desmama destes ${crias}?`,
          description: `Fora da idade usual${faixa} ou já desmamados: ${(error.message ?? '')
            .replace('DESMAMA_CONFIRMAR:', '')
            .trim()}.`,
          confirmText: 'Confirmar',
          cancelText: 'Voltar',
        });
        if (!ok) {
          return null;
        }
        resp = await chamar(true);
      }
      if (resp.queued) {
        return { desmamados: selecionados.length, sem_mae: [] as string[], queued: true };
      }
      if (resp.error) {
        throw new Error(resp.error.message);
      }
      return { ...(resp.data as { desmamados: number; sem_mae: string[] }), queued: false };
    },
    onSuccess: (r) => {
      if (!r) {
        return;
      }
      if (r.queued) {
        toast(
          'Sem sinal: a desmama ficou guardada neste aparelho e será enviada quando houver conexão.',
          {
            icon: '📴',
          }
        );
        fechar();
        return;
      }
      toast.success(
        r.desmamados === 1 ? `1 ${cria} desmamado.` : `${r.desmamados} ${crias} desmamados.`
      );
      if (r.sem_mae.length > 0) {
        toast(
          `Sem mãe identificada: ${r.sem_mae.slice(0, 10).join(', ')}. A desmama ficou só no ${cria}.`,
          { duration: 8000 }
        );
      }
      for (const chave of ['report', 'estacao_monta_fatos', 'desmama_bezerros', 'animal']) {
        queryClient.invalidateQueries({ queryKey: [chave] });
      }
      fechar();
    },
    onError: (e: Error) => toast.error(e.message),
  });

  return (
    <SidePanel
      isOpen={isOpen}
      onClose={fechar}
      onSubmit={(e) => {
        e.preventDefault();
        salvar.mutate();
      }}
      title={
        corrigir?.nome
          ? `Desmamar ${corrigir.nome}`
          : corrigir
            ? 'Corrigir desmama'
            : 'Desmamar lote'
      }
      subtitle={corrigir ? 'Data e peso da desmama' : `Data, peso e lote de recria dos ${crias}`}
      icon={Scale}
      size="large"
      submitLabel={
        corrigir
          ? corrigir.nome
            ? 'Desmamar'
            : 'Salvar correção'
          : selecionados.length > 0
            ? concordar(`Desmamar ${selecionados.length} ${cria}(s)`)
            : 'Desmamar'
      }
      submitDisabled={selecionados.length === 0}
      loading={salvar.isPending}
    >
      <div className="estacao-formulario">
        {!activeFarmId ? (
          <p className="estacao-aviso">Escolha uma fazenda para lançar a desmama.</p>
        ) : (
          <>
            <div className="linha">
              {!corrigir && (
                <div className="tauze-field-group">
                  <label className="tauze-label" htmlFor="desmama-lote">
                    Lote dos {crias}
                  </label>
                  <select
                    id="desmama-lote"
                    className="tauze-input"
                    value={loteId}
                    onChange={(e) => {
                      setLoteId(e.target.value);
                      setLinhas({});
                    }}
                  >
                    <option value="">Escolha o lote</option>
                    {lotes.map((l) => (
                      <option key={l.id} value={l.id}>
                        {l.nome}
                      </option>
                    ))}
                    <option value={SEM_LOTE}>{Crias} sem lote</option>
                  </select>
                </div>
              )}
              <div className="tauze-field-group">
                <label className="tauze-label" htmlFor="desmama-data">
                  Data da desmama
                </label>
                <input
                  id="desmama-data"
                  type="date"
                  className="tauze-input"
                  max={hoje}
                  value={data}
                  onChange={(e) => setData(e.target.value)}
                />
              </div>
              {!corrigir && (
                <div className="tauze-field-group">
                  <label className="tauze-label" htmlFor="desmama-destino">
                    Lote de recria
                  </label>
                  <select
                    id="desmama-destino"
                    className="tauze-input"
                    value={destinoId}
                    onChange={(e) => setDestinoId(e.target.value)}
                  >
                    <option value="">Continuam no mesmo lote</option>
                    {lotes
                      .filter((l) => l.id !== loteId)
                      .map((l) => (
                        <option key={l.id} value={l.id}>
                          {l.nome}
                        </option>
                      ))}
                  </select>
                </div>
              )}
            </div>

            {erroLista ? (
              <p className="estacao-aviso atencao">
                Não foi possível carregar os {crias}: {(erroLista as Error).message}
              </p>
            ) : (corrigir || loteId) && isFetching ? (
              <p className="estacao-aviso">Carregando…</p>
            ) : corrigir && bezerros.length === 0 ? (
              <p className="estacao-aviso">
                Este animal não está mais no rebanho desta fazenda: a desmama não pode ser
                corrigida.
              </p>
            ) : loteId && bezerros.length === 0 ? (
              <p className="estacao-aviso">
                Nenhum animal com até 15 meses e data de nascimento informada neste lote.
              </p>
            ) : bezerros.length > 0 ? (
              <>
                <div className="estacao-rolagem" style={{ maxHeight: 480 }}>
                  <table className="tabela-quadro estacao-tabela">
                    <thead>
                      <tr>
                        <th>
                          <input
                            type="checkbox"
                            aria-label={`Marcar todos os ${crias}`}
                            checked={selecionados.length === bezerros.length}
                            onChange={(e) =>
                              setLinhas(
                                Object.fromEntries(
                                  bezerros.map((b) => [
                                    b.id,
                                    { ...linhaDe(b), marcado: e.target.checked },
                                  ])
                                )
                              )
                            }
                          />
                        </th>
                        <th>{Cria}</th>
                        <th>Mãe</th>
                        <th className="num">Idade</th>
                        <th>Peso (kg)</th>
                        {comAjuste && <th className="num">Ajustado {ajusteDias} d</th>}
                      </tr>
                    </thead>
                    <tbody>
                      {bezerros.map((b) => {
                        const l = linhaDe(b);
                        const idade = diasEntre(b.data_nascimento, data || hoje);
                        const aj = pesoDesmamaAjustado(
                          numeroBr(l.peso),
                          idade,
                          b.peso_inicial,
                          b.especie_id
                        );
                        return (
                          <tr key={b.id}>
                            <td>
                              <input
                                type="checkbox"
                                aria-label={`Desmamar ${nomeDe(b)}`}
                                checked={l.marcado}
                                onChange={(e) => upd(b, { marcado: e.target.checked })}
                              />
                            </td>
                            <td>
                              <strong>{nomeDe(b)}</strong>{' '}
                              <span className="fraco">{b.sexo === 'F' ? 'fêmea' : 'macho'}</span>
                              {b.data_desmama && (
                                <div className="fraco">
                                  já desmamado em {formatDateBR(b.data_desmama)}
                                  {b.peso_desmama ? ` com ${numero(b.peso_desmama)} kg` : ''}
                                </div>
                              )}
                            </td>
                            <td>{(b.mae_id && maes[b.mae_id]) || b.mae_brinco || '—'}</td>
                            <td className="num">{idade} d</td>
                            <td>
                              <input
                                className="tauze-input"
                                style={{ width: 90 }}
                                inputMode="decimal"
                                aria-label={`Peso de ${nomeDe(b)}`}
                                value={l.peso}
                                onChange={(e) =>
                                  upd(b, {
                                    peso: e.target.value,
                                    marcado: e.target.value.trim() ? true : l.marcado,
                                  })
                                }
                              />
                            </td>
                            {comAjuste && (
                              <td className="num">
                                {aj && !peloNome(b) ? `${numero(aj.kg)} kg` : '—'}
                                {aj?.estimado && !peloNome(b) && (
                                  <div className="fraco">
                                    nascer estimado:{' '}
                                    {numero(regraDaTela?.pesoNascerPresumidoKg ?? 30)} kg
                                  </div>
                                )}
                              </td>
                            )}
                          </tr>
                        );
                      })}
                    </tbody>
                  </table>
                </div>
                <p className="estacao-aviso">
                  {resumo !== null && `Média ajustada a ${ajusteDias} dias: ${numero(resumo)} kg. `}
                  {semPeso > 0 &&
                    comAjuste &&
                    concordar(
                      `${semPeso} marcado(s) sem peso: entram na taxa de desmama, mas não nos quilos por ${palavraDoPapel('matriz', especieId)}.`
                    )}
                </p>
              </>
            ) : null}
          </>
        )}
      </div>
    </SidePanel>
  );
};
