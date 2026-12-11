-- Mejora la explicación de elegibilidad y el historial sin cambiar acceso ni contratos.
BEGIN;
CREATE OR REPLACE FUNCTION public.fn_rrhh_contratos_historial(p_actor bigint,p_id bigint) RETURNS jsonb
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
 DECLARE r jsonb;
 BEGIN
  IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'hr.view'),false) THEN RAISE EXCEPTION 'CONTRATO_DENEGADO'; END IF;
  r:=rrhh_contratos_privado.resumen(p_id);
  IF r IS NULL THEN RAISE EXCEPTION 'CONTRATO_NO_ENCONTRADO'; END IF;
  RETURN jsonb_build_object('resumen',r,'contratos',(
   SELECT coalesce(jsonb_agg(jsonb_build_object('idContrato',c.id_contrato,'modalidad',c.modalidad,
    'fechaInicio',c.fecha_inicio,'fechaFin',c.fecha_fin,'fechaTerminacion',c.fecha_terminacion,'motivo',c.motivo,
    'idUsuarioRegistro',c.id_usuario_registro,'nombreUsuarioRegistro',NULLIF(btrim(concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno)),''),'fechaRegistro',c.fecha_registro)
    ORDER BY c.fecha_inicio DESC),'[]'::jsonb)
    FROM rrhh_contratos_privado.contratos c
    LEFT JOIN public.seg_usuarios u ON u.id_usuario=c.id_usuario_registro
    LEFT JOIN public.core_personas p ON p.id_persona=u.id_persona
    WHERE c.id_trabajador=p_id));
 END $$;
-- Agrega solo información mínima al procedimiento ya protegido por users.create.
-- No altera la condición de elegibilidad ni amplía permisos de historial.
DO $patch$
DECLARE d text; a text:=$anchor$'documentoListo',COALESCE(apto.documento_listo,FALSE)$anchor$;
 b text:=$replacement$'documentoListo',COALESCE(apto.documento_listo,FALSE),
    'contratoLaboral',(SELECT jsonb_build_object('estado',s.r->>'estado','fechaInicio',s.r->>'fechaInicio','accesoLaboral',s.r->'accesoLaboral')
      FROM public.rrhh_trabajadores t
      CROSS JOIN LATERAL (SELECT rrhh_contratos_privado.resumen(t.id_trabajador) AS r) s
      WHERE t.id_persona=p.id_persona LIMIT 1)$replacement$;
BEGIN
 d:=pg_get_functiondef('public.sp_listar_personas_sin_usuario(bigint)'::regprocedure);
 IF strpos(d,a)=0 OR strpos(d,'''contratoLaboral''')>0 THEN RAISE EXCEPTION 'CONTRATO_ELEGIBILIDAD_ANCLA_INVALIDA'; END IF;
 EXECUTE replace(d,a,b);
END $patch$;
COMMIT;
