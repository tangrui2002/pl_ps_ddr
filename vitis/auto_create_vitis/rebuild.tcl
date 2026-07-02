set projpath [pwd]/..
setws $projpath
importprojects $projpath/top
importprojects $projpath/hello
platform active top
domain active
platform generate
sysproj build -name hello_system
