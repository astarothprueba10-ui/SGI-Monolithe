package monolithe.cms_service.controller;

import lombok.RequiredArgsConstructor;
import org.springframework.dao.DataAccessException;
import org.springframework.http.*;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.server.ResponseStatusException;

/** Lectura pública: únicamente inventario autorizado, sin archivos ni datos privados. */
@RestController
@RequestMapping("/api/public/proyectos")
@RequiredArgsConstructor
public class PlanoPublicController {
    private final JdbcTemplate jdbc;

    @GetMapping(value="/{id}/plano",produces=MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<String> plano(@PathVariable Long id){
        if(id==null||id<=0)throw new ResponseStatusException(HttpStatus.NOT_FOUND);
        try{
            String json=jdbc.queryForObject(
                "SELECT sgi_captacion_privada.plano_publico_v1(CAST(? AS bigint))::text",String.class,id);
            if(json==null)return ResponseEntity.notFound().cacheControl(CacheControl.noStore()).build();
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).contentType(MediaType.APPLICATION_JSON).body(json);
        }catch(DataAccessException ex){
            throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,"No se pudo consultar el plano.");
        }
    }
}
