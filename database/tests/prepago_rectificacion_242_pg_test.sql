DO $$
DECLARE a jsonb:='[{"idCuota":1,"numero":1,"idEstado":1,"fechaVencimiento":"2027-02-01","capital":90,"interes":10,"importe":100,"fechaPagoCompleto":null}]';
 b jsonb; actor bigint; rol text;
BEGIN
 b:=jsonb_set(a,'{0,idEstado}','9');
 PERFORM sgi_finanzas_privado.fn_prepago_validar_cuotas_restauracion_v1(a,b);
 BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_validar_cuotas_restauracion_v1(a,jsonb_set(b,'{0,importe}','99'));
 RAISE EXCEPTION 'Importe alterado aceptado';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'PREPAGO_CONFLICTO|%' THEN RAISE; END IF; END;
 BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_validar_cuotas_restauracion_v1(a,'[]'::jsonb);
 RAISE EXCEPTION 'Cronograma incompleto aceptado';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'PREPAGO_CONFLICTO|%' THEN RAISE; END IF; END;
 SELECT u.id_usuario INTO actor FROM public.seg_usuarios u JOIN public.cfg_estados_usuario e USING(id_estado_usuario)
 WHERE e.activo AND e.permite_acceso AND (u.bloqueado_hasta IS NULL OR u.bloqueado_hasta<=now())
 AND public.fn_usuario_tiene_permiso_seguridad(u.id_usuario,'finance.view'::varchar)
 AND public.fn_usuario_tiene_permiso_seguridad(u.id_usuario,'finance.edit'::varchar) LIMIT 1;
 IF actor IS NULL THEN RAISE EXCEPTION 'Sin actor de prueba'; END IF;
 BEGIN
 PERFORM sgi_finanzas_privado.sp_fin_prepago_rectificar_imputacion_v1(actor,gen_random_uuid(),gen_random_uuid(),'Motivo de prueba','Evidencia prueba');
 RAISE EXCEPTION 'Rectificacion habilitada';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'PREPAGO_REVISION_BLOQUEADA|%' THEN RAISE; END IF; END;
 FOREACH rol IN ARRAY ARRAY['anon','authenticated','service_role','sigi_app_user','sgi_backend_user'] LOOP
 IF has_table_privilege(rol,'sgi_finanzas_privado.pag_rectificaciones_prepago_v1','SELECT,INSERT,UPDATE,DELETE')
 OR has_function_privilege(rol,'sgi_finanzas_privado.sp_fin_prepago_rectificar_imputacion_v1(bigint,uuid,uuid,text,text)','EXECUTE')
 THEN RAISE EXCEPTION 'Acceso indebido'; END IF;
 END LOOP;
 IF sgi_finanzas_privado.fn_prepago_rectificacion_habilitada_v1() OR sgi_finanzas_privado.fn_prepago_ejecucion_habilitada_v1()
 THEN RAISE EXCEPTION 'Gate abierto'; END IF;
END $$;
SELECT '242: integridad de cuotas, bloqueo y permisos aprobados' resultado;
