import { z } from 'zod';
import { getTodayStr } from '../utils/date';

export const reproductionEventSchema = z
  .object({
    animal_id: z.string().min(1, 'Selecione um animal.'),
    tipo_evento: z.enum(['IATF', 'Palpação', 'Parto', 'Monta', 'Secagem']),
    data_evento: z.string().min(1, 'A data do evento é obrigatória.'),
    status: z.enum(['pending', 'completed', 'cancelled', 'draft']),
    tecnico: z.string().optional(),
    observacoes: z.string().optional(),

    // Mutating fields based on tipo_evento
    resultado: z.string().optional(),
    resultado_diagnostico: z.string().optional(),
    dias_gestacao: z.string().optional(),
    numero_fetos: z.string().optional(),
    metodo_diagnostico: z.string().optional(),
    touro: z.string().optional(),
    partida_semen: z.string().optional(),
    ecc: z.string().optional(),
    sexo_cria: z.string().optional(),
    id_cria: z.string().optional(),
    peso_nascimento: z.string().optional(),
    retencao_placenta: z.boolean().optional(),
    dificuldade_parto: z.number().optional(),
    periodo_secagem: z.union([z.string(), z.number()]).optional(),
    teat_sealant: z.boolean().optional(),
  })
  .superRefine((data, ctx) => {
    // Compara texto AAAA-MM-DD com o dia local de hoje. Antes usava
    // new Date('AAAA-MM-DD') (UTC) contra "agora", o que falha perto da virada do dia.
    if (data.status === 'completed' && data.data_evento > getTodayStr()) {
      ctx.addIssue({
        code: z.ZodIssueCode.custom,
        message: 'Não é possível concluir um evento com data no futuro. Use o status "Agendado".',
        path: ['data_evento'],
      });
    }

    // Protocolo hormonal é da IATF (monta natural não tem) e é OPCIONAL: exigi-lo
    // travava o lançamento em fazendas que ainda não cadastraram protocolos.

    if (data.tipo_evento === 'Palpação') {
      if (!data.resultado_diagnostico) {
        ctx.addIssue({
          code: z.ZodIssueCode.custom,
          message: 'O diagnóstico é obrigatório.',
          path: ['resultado_diagnostico'],
        });
      }
      if (data.resultado_diagnostico === 'Prenha' && data.dias_gestacao) {
        const dias = Number(data.dias_gestacao);
        if (!Number.isFinite(dias) || dias < 1 || dias > 300) {
          ctx.addIssue({
            code: z.ZodIssueCode.custom,
            message: 'Dias de gestação deve estar entre 1 e 300.',
            path: ['dias_gestacao'],
          });
        }
      }
    }

    if (data.tipo_evento === 'Parto' && data.peso_nascimento) {
      const peso = Number(data.peso_nascimento);
      if (!Number.isFinite(peso) || peso <= 0 || peso > 90) {
        ctx.addIssue({
          code: z.ZodIssueCode.custom,
          message: 'Peso ao nascer deve estar entre 1 e 90 kg.',
          path: ['peso_nascimento'],
        });
      }
    }

    if (data.tipo_evento === 'Parto') {
      if (!data.resultado) {
        ctx.addIssue({
          code: z.ZodIssueCode.custom,
          message: 'A condição do parto é obrigatória.',
          path: ['resultado'],
        });
      }
    }
  });

export type ReproductionEventData = z.infer<typeof reproductionEventSchema>;
