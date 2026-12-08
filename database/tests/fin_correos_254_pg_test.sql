DO $$ BEGIN
 IF has_function_privilege('anon','sgi_finanzas_privado.sp_reservar_correo_pago_v1()','EXECUTE') OR has_function_privilege('authenticated','sgi_finanzas_privado.sp_reservar_correo_pago_v1()','EXECUTE') THEN RAISE EXCEPTION 'Cola expuesta'; END IF;
 IF has_table_privilege('anon','sgi_finanzas_privado.avisos_correo_pago_v1','SELECT') THEN RAISE EXCEPTION 'Tabla expuesta'; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_trigger WHERE tgname='trg_correo_pago_estado_v1' AND tgdeferrable AND tginitdeferred) THEN RAISE EXCEPTION 'Aviso no diferido'; END IF;
END $$;