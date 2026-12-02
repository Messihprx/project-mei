-- ============================================================
-- CONTA PADRÃO NO CADASTRO
-- Rode este script no Supabase > SQL Editor.
--
-- Requisito: sql/contas_financeiras.sql já executado (tabela public.contas).
--
-- O que faz:
--   1. Atualiza a trigger handle_new_user para criar, além do perfil,
--      uma conta "Caixa do Negócio" para todo usuário novo.
--   2. Cria o mesmo "Caixa do Negócio" para usuários que já existem e ainda
--      não têm nenhuma conta (retroativo).
--
-- Idempotente: pode rodar mais de uma vez. A conta só é criada quando
-- o usuário realmente não tem nenhuma (nem ativa, nem inativada).
-- ============================================================

CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY definer SET search_path = public
AS $$
BEGIN
  INSERT INTO public.perfis (id, nome_completo, email, plano, criado_em)
  VALUES (
    new.id,
    COALESCE(
      new.raw_user_meta_data->>'nome',
      new.raw_user_meta_data->>'full_name',
      new.raw_user_meta_data->>'name'
    ),
    new.email,
    'gratuito',
    timezone('utc'::text, now())
  )
  ON CONFLICT (id) DO NOTHING;

  -- Se a migração de contas ainda não rodou, o cadastro não pode falhar.
  IF to_regclass('public.contas') IS NOT NULL THEN
    IF NOT EXISTS (
      SELECT 1 FROM public.contas WHERE user_id = new.id
    ) THEN
      INSERT INTO public.contas (
        user_id, nome, tipo, finalidade, saldo_inicial, saldo_atual
      ) VALUES (
        new.id, 'Caixa do Negócio', 'caixa', 'negocio', 0, 0
      );
    END IF;
  END IF;

  RETURN new;
END;
$$;

-- Garante que a trigger continua ativa (recriar evita versão antiga em cache).
DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE PROCEDURE public.handle_new_user();

-- Retroativo: usuários existentes sem nenhuma conta recebem o Caixa do Negócio.
DO $$
BEGIN
  IF to_regclass('public.contas') IS NOT NULL THEN
    INSERT INTO public.contas (
      user_id, nome, tipo, finalidade, saldo_inicial, saldo_atual
    )
    SELECT u.id, 'Caixa do Negócio', 'caixa', 'negocio', 0, 0
    FROM auth.users u
    WHERE NOT EXISTS (
      SELECT 1 FROM public.contas c WHERE c.user_id = u.id
    );
  END IF;
END $$;

-- Conferência rápida: lista usuários que continuam sem conta.
-- (Deve retornar vazio depois do script.)
SELECT u.id, u.email
FROM auth.users u
WHERE NOT EXISTS (
  SELECT 1 FROM public.contas c WHERE c.user_id = u.id
);
