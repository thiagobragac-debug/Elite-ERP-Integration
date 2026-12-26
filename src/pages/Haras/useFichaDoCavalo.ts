import { useQuery } from '@tanstack/react-query';
import { useTenantFarm } from '../../contexts/TenantContext';
import { supabase } from '../../lib/supabase';
import { buscarPaisDosCavalos, type PaiOuMae } from './usePlantel';

export type Posicao = 'P' | 'M' | 'PP' | 'PM' | 'MP' | 'MM';

export interface Parente {
  /** Preenchido quando o parente está no cadastro. */
  animal_id: string | null;
  nome: string | null;
  registro: string | null;
  raca: string | null;
  status: string | null;
  /** Ficha onde este parente é informado: a do pai ou da mãe, quando eles são cadastrados. */
  informar_em: string | null;
}
export type Genealogia = Partial<Record<Posicao, Parente>>;

export const NOME_DO_PARENTE: Record<Posicao, string> = {
  P: 'Pai',
  M: 'Mãe',
  PP: 'Avô, pai do pai',
  PM: 'Avó, mãe do pai',
  MP: 'Avô, pai da mãe',
  MM: 'Avó, mãe da mãe',
};

export const buscarGenealogia = async (animalId: string): Promise<Genealogia> => {
  const { data, error } = await supabase.rpc('haras_genealogia', { p_animal: animalId });
  if (error) {
    throw error;
  }
  return (data ?? {}) as Genealogia;
};

export const useGenealogia = (animalId: string) =>
  useQuery({
    queryKey: ['animal', 'haras-genealogia', animalId],
    queryFn: () => buscarGenealogia(animalId),
  });

export interface Cria {
  id: string;
  brinco: string;
  nome: string | null;
  sexo: string | null;
  data_nascimento: string | null;
  status: string | null;
  categoria: string | null;
  castrado: boolean | null;
  tipo_id: string | null;
  haras_uso: string | null;
  haras_papel: string | null;
  pais?: { P?: PaiOuMae; M?: PaiOuMae };
}

export const useCrias = (animalId: string) => {
  const { activeTenantId } = useTenantFarm();
  return useQuery({
    queryKey: ['animal', 'haras-crias', animalId],
    enabled: !!activeTenantId,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('animais')
        .select(
          'id, brinco, nome, sexo, data_nascimento, status, categoria, castrado, tipo_id, haras_uso, haras_papel'
        )
        .eq('tenant_id', activeTenantId)
        .or(`mae_id.eq.${animalId},pai_id.eq.${animalId}`)
        .is('deleted_at', null)
        .order('data_nascimento', { ascending: false, nullsFirst: false })
        .limit(500);
      if (error) {
        throw error;
      }
      const crias = (data ?? []) as Cria[];
      const pais = await buscarPaisDosCavalos(crias.map((c) => c.id));
      return crias.map((c) => ({ ...c, pais: pais.get(c.id) }));
    },
  });
};

export type TipoDeArquivo =
  | 'foto'
  | 'registro'
  | 'dna'
  | 'exame'
  | 'resenha'
  | 'contrato'
  | 'outro';

export const NOME_DO_ARQUIVO: Record<TipoDeArquivo, string> = {
  foto: 'Foto',
  registro: 'Registro',
  dna: 'DNA',
  exame: 'Exame ou laudo',
  resenha: 'Resenha',
  contrato: 'Contrato',
  outro: 'Outro',
};

export interface ArquivoDoCavalo {
  id: string;
  tipo: TipoDeArquivo;
  nome: string;
  caminho: string;
  tamanho: number | null;
  principal: boolean;
  data_documento: string | null;
  created_at: string;
  /** Só as fotos: endereço que vale por uma hora. */
  url?: string;
}

export const BALDE_DOS_ARQUIVOS = 'animais-arquivos';
/** Listas do plantel inteiro que mudam quando um arquivo entra ou sai. */
export const CHAVE_DOS_DOCUMENTOS = ['animal', 'haras-documentos'];
export const CHAVE_DOS_REGISTROS = ['animal', 'haras-registros'];
export const chaveDosArquivos = (animalId: string) => ['animal', 'haras-arquivos', animalId];

export const useArquivosDoCavalo = (animalId: string) =>
  useQuery({
    queryKey: chaveDosArquivos(animalId),
    staleTime: 30 * 60_000,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('animais_arquivos')
        .select('id, tipo, nome, caminho, tamanho, principal, data_documento, created_at')
        .eq('animal_id', animalId)
        .order('principal', { ascending: false })
        .order('created_at', { ascending: false })
        .limit(500);
      if (error) {
        throw error;
      }
      const arquivos = (data ?? []) as ArquivoDoCavalo[];
      const fotos = arquivos.filter((a) => a.tipo === 'foto').map((a) => a.caminho);
      if (fotos.length === 0) {
        return arquivos;
      }
      const { data: links } = await supabase.storage
        .from(BALDE_DOS_ARQUIVOS)
        .createSignedUrls(fotos, 3600);
      const url = new Map((links ?? []).map((l) => [l.path, l.signedUrl]));
      return arquivos.map((a) => ({ ...a, url: url.get(a.caminho) || undefined }));
    },
  });
