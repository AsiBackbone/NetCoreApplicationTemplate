using ContosoPortal.Notices;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

namespace ContosoPortal.Web.Controllers;

/// <summary>
/// Shows public notices.
/// </summary>
public class NoticesController : Controller
{
    /// <summary>
    /// Lists the published notices. This action is public on purpose. Any action added to this controller still
    /// requires a signed-in user, because the attribute is on the action and not on the class.
    /// </summary>
    /// <returns>The notices page.</returns>
    [AllowAnonymous]
    [HttpGet("/notices")]
    public IActionResult Index()
    {
        return View(PublicNotices.All);
    }
}
