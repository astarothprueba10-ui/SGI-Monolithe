-- Limita el selector a expedientes de clientes activos o trabajadores vinculados.
-- No borra personas ni cambia la elegibilidad de las relaciones existentes.
BEGIN;
DO $patch$
DECLARE d text; a text:=$anchor$WHERE p.activo IS TRUE
   AND NOT EXISTS (SELECT 1 FROM public.seg_usuarios u WHERE u.id_persona=p.id_persona)$anchor$;
 b text:=$replacement$WHERE p.activo IS TRUE
   AND jsonb_array_length(rel.relaciones)>0
   AND NOT EXISTS (SELECT 1 FROM public.seg_usuarios u WHERE u.id_persona=p.id_persona)$replacement$;
BEGIN
 d:=pg_get_functiondef('public.sp_listar_personas_sin_usuario(bigint)'::regprocedure);
 IF strpos(d,a)=0 OR strpos(d,'jsonb_array_length(rel.relaciones)>0')>0 THEN RAISE EXCEPTION 'SELECTOR_RELACIONES_ANCLA_INVALIDA'; END IF;
 EXECUTE replace(d,a,b);
END $patch$;
COMMIT;
