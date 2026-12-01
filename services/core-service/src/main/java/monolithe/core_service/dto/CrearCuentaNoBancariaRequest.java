package monolithe.core_service.dto;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;

public record CrearCuentaNoBancariaRequest(
 @NotBlank @Size(max=30) String tipo,
 @NotBlank @Size(max=120) String nombre,
 @NotBlank @Size(max=120) String entidad,
 @NotBlank @Size(max=180) String titular,
 @Size(max=30) String numero,
 @NotBlank @Size(max=3) String moneda
) {}
