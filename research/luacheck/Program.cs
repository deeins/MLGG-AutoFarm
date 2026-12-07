using System;
using System.IO;
using MoonSharp.Interpreter;

class Program
{
    static int Main(string[] args)
    {
        if (args.Length < 1) { Console.WriteLine("usage: luacheck <file.lua>"); return 2; }
        var path = args[0];
        var code = File.ReadAllText(path);
        try
        {
            var s = new Script(CoreModules.Preset_SoftSandbox);
            s.DoString(code, null, path);
            Console.WriteLine("OK");
            return 0;
        }
        catch (SyntaxErrorException e)
        {
            Console.WriteLine("SYNTAX: " + e.DecoratedMessage);
            return 1;
        }
        catch (Exception e)
        {
            Console.WriteLine("ERROR: " + e.GetType().Name + ": " + e.Message);
            return 1;
        }
    }
}
