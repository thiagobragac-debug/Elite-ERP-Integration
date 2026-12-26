import { useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { supabase } from '../../lib/supabase';
import type { PotroDoHaras, RegistrosDoHaras } from '../../utils/harasRegistros';
import { erroDoHaras } from './erroDoHaras';
import {
  CHAVE_DOS_DOCUMENTOS,
  CHAVE_DOS_REGISTROS,
  type ArquivoDoCavalo,
} from './useFichaDoCavalo';
import { useRelerReproducao } from './useReproducaoDoHaras';

/* As chaves começam por 'animal': mudar a ficha, a reprodução ou os arquivos já manda reler. */

export const useRegistros = (ligado = true) => {
  const { activeTenantId, activeFarmId } = useFarmFilter();
  return useQuery({
    queryKey: [...CHAVE_DOS_REGISTROS, activeTenantId, activeFarmId],
    enabled: ligado && !!activeTenantId,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('haras_registros', {
        p_fazenda: activeFarmId || null,
      });
      if (error) {
        throw error;
      }
      return data as unknown as RegistrosDoHaras;
    },
  });
};

export const usePotros = () => {
  const { activeTenantId, activeFarmId } = useFarmFilter();
  return useQuery({
    queryKey: ['animal', 'haras-potros', activeTenantId, activeFarmId],
    enabled: !!activeTenantId,
    queryFn: async () => {
      const { data, error } = await supabase.rpc('haras_potros', {
        p_fazenda: activeFarmId || null,
      });
      if (error) {
        throw error;
      }
      return data as unknown as {
        potros: PotroDoHaras[];
        serie: { mes: string; potros: number }[];
      };
    },
  });
};

export const usePesagensDoPotro = (animalId: string) =>
  useQuery({
    queryKey: ['animal', 'haras-pesagens', animalId],
    enabled: !!animalId,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('pesagens')
        .select('id, data_pesagem, peso')
        .eq('animal_id', animalId)
        .is('deleted_at', null)
        .order('data_pesagem', { ascending: false })
        .limit(500);
      if (error) {
        throw error;
      }
      return (data ?? []).map((p) => ({
        id: p.id as string,
        data: p.data_pesagem as string,
        peso: Number(p.peso),
      }));
    },
  });

export interface DocumentoDoPlantel extends ArquivoDoCavalo {
  animal_id: string;
  animais: { nome: string | null; brinco: string } | null;
}

export const useDocumentosDoPlantel = (ligado: boolean) => {
  const { activeTenantId, activeFarmId } = useFarmFilter();
  return useQuery({
    queryKey: [...CHAVE_DOS_DOCUMENTOS, activeTenantId, activeFarmId],
    enabled: ligado && !!activeTenantId,
    queryFn: async () => {
      let q = supabase
        .from('animais_arquivos')
        .select(
          'id, tipo, nome, caminho, tamanho, principal, data_documento, created_at, animal_id, animais!inner(nome, brinco)'
        )
        .eq('tenant_id', activeTenantId as string)
        .neq('tipo', 'foto')
        .eq('animais.haras_uso', 'criacao')
        .is('animais.deleted_at', null);
      if (activeFarmId) {
        q = q.eq('animais.fazenda_id', activeFarmId);
      }
      const { data, error } = await q.order('created_at', { ascending: false }).limit(1000);
      if (error) {
        throw error;
      }
      return (data ?? []) as unknown as DocumentoDoPlantel[];
    },
  });
};

export interface AnimalDaCriacao {
  id: string;
  nome: string;
}

export const useAnimaisDaCriacao = () => {
  const { activeTenantId, activeFarmId } = useFarmFilter();
  return useQuery({
    queryKey: ['animal', 'haras-escolha', activeTenantId, activeFarmId],
    enabled: !!activeTenantId,
    queryFn: async () => {
      let q = supabase
        .from('animais')
        .select('id, nome, brinco')
        .eq('tenant_id', activeTenantId as string)
        .eq('especie_id', 'equino')
        .eq('haras_uso', 'criacao')
        .is('deleted_at', null);
      if (activeFarmId) {
        q = q.eq('fazenda_id', activeFarmId);
      }
      const { data, error } = await q.order('nome').limit(1000);
      if (error) {
        throw error;
      }
      return (data ?? [])
        .map((a) => ({ id: a.id as string, nome: (a.nome || a.brinco) as string }))
        .sort((a, b) => a.nome.localeCompare(b.nome, 'pt-BR'));
    },
  });
};

/** Grava e relê. Devolve true quando deu certo; o erro já aparece para a pessoa. */
export const useGravarRegistro = () => {
  const reler = useRelerReproducao();
  const [salvando, setSalvando] = useState(false);
  const gravar = async (funcao: string, dados: Record<string, unknown>, feito: string) => {
    setSalvando(true);
    try {
      const { error } = await supabase.rpc(funcao, dados);
      if (error) {
        toast.error(erroDoHaras(error), { duration: 9000 });
        return false;
      }
      toast.success(feito);
      reler();
      return true;
    } catch (e) {
      toast.error(erroDoHaras(e), { duration: 9000 });
      return false;
    } finally {
      setSalvando(false);
    }
  };
  return { gravar, salvando };
};
