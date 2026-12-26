{
  beskar = [
    {
      name = "t3";
      httpsPort = 443;
      localPort = 3773;
      manager = "t3-service";
    }
    {
      name = "cliproxyapi";
      httpsPort = 8317;
      localPort = 8317;
      manager = "activation";
    }
    {
      name = "hermes";
      httpsPort = 9443;
      localPort = 9120;
      manager = "activation";
    }
    {
      name = "openclaw";
      httpsPort = 18789;
      localPort = 18789;
      manager = "activation";
    }
  ];

  kyber = [
    {
      name = "t3";
      httpsPort = 443;
      localPort = 3773;
      manager = "t3-service";
    }
    {
      name = "crabbox";
      httpsPort = 10443;
      localPort = 18080;
      manager = "activation";
    }
    {
      name = "cliproxyapi";
      httpsPort = 8317;
      localPort = 8317;
      manager = "activation";
    }
  ];

  kamino1 = [
    {
      name = "cliproxyapi";
      httpsPort = 8317;
      localPort = 8317;
      manager = "activation";
    }
  ];

  matic = [
    {
      name = "t3";
      httpsPort = 443;
      localPort = 3773;
      manager = "activation";
    }
  ];
}
