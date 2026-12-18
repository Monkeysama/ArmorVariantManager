local Styles = {
    default = "silver",
    options = {
        {value="amber", label="dissolve_style_amber"},
        {value="silver", label="dissolve_style_silver"},
        {value="ink", label="dissolve_style_ink"},
        {value="plain", label="dissolve_style_plain"},
    },
    indices = {},
}
for index, option in ipairs(Styles.options) do Styles.indices[option.value] = index end
return Styles
